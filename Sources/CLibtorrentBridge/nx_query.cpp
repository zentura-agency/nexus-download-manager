// Read-only queries: status, files, peers, trackers, pieces, metadata.
#include "nx_internal.hpp"

#include <libtorrent/announce_entry.hpp>
#include <libtorrent/bdecode.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/peer_info.hpp>
#include <libtorrent/torrent_status.hpp>

#include <chrono>
#include <ctime>

namespace {

const lt::status_flags_t kStatusFlags = lt::torrent_handle::query_torrent_file | lt::torrent_handle::query_name |
                                        lt::torrent_handle::query_save_path |
                                        lt::torrent_handle::query_distributed_copies |
                                        lt::torrent_handle::query_accurate_download_counters;

void fill_status(nx_session *s, const lt::torrent_status &st, nx_torrent_status *o) {
    using namespace lt;
    std::memset(o, 0, sizeof(*o));
    nx::copy_hash(o->info_hash, nx::key_for(s, st.handle));
    o->state = static_cast<int>(st.state);
    o->is_paused = (st.flags & torrent_flags::paused) ? 1 : 0;
    o->is_auto_managed = (st.flags & torrent_flags::auto_managed) ? 1 : 0;
    o->is_sequential = (st.flags & torrent_flags::sequential_download) ? 1 : 0;
    o->has_metadata = st.has_metadata ? 1 : 0;
    o->is_seeding = st.is_seeding ? 1 : 0;
    o->is_finished = st.is_finished ? 1 : 0;
    o->need_save_resume = st.need_save_resume ? 1 : 0;
    o->has_error = st.errc ? 1 : 0;
    o->progress = static_cast<double>(st.progress);
    o->download_rate = st.download_payload_rate;
    o->upload_rate = st.upload_payload_rate;
    o->num_peers = st.num_peers;
    o->num_seeds = st.num_seeds;
    o->list_peers = st.list_peers;
    o->list_seeds = st.list_seeds;
    o->num_complete = st.num_complete;
    o->num_incomplete = st.num_incomplete;
    o->total_wanted = st.total_wanted;
    o->total_wanted_done = st.total_wanted_done;
    o->total_done = st.total_done;
    o->all_time_download = st.all_time_download;
    o->all_time_upload = st.all_time_upload;
    o->total_payload_download = st.total_payload_download;
    o->total_payload_upload = st.total_payload_upload;
    o->active_duration = st.active_duration.count();
    o->finished_duration = st.finished_duration.count();
    o->seeding_duration = st.seeding_duration.count();
    o->distributed_copies = static_cast<double>(st.distributed_copies);
    o->queue_position = static_cast<int>(st.queue_position);
    o->max_connections = st.connections_limit;
    o->max_uploads = st.uploads_limit;
    o->added_time = static_cast<int64_t>(st.added_time);
    o->completed_time = static_cast<int64_t>(st.completed_time);
    if (auto ti = st.torrent_file.lock()) {
        o->is_private = ti->priv() ? 1 : 0;
        o->piece_length = ti->piece_length();
        o->num_pieces = ti->num_pieces();
        const auto &fs = ti->files();
        int64_t total = 0;
        for (auto i : fs.file_range())
            if (!fs.pad_file_at(i)) total += fs.file_size(i);
        o->total_size = total;
    }
    o->name = nx::dup_string(st.name);
    o->save_path = nx::dup_string(st.save_path);
    std::string error;
    if (st.errc) {
        error = st.errc.message();
        if (st.error_file >= lt::file_index_t{0}) error += " (file " + std::to_string(static_cast<int>(st.error_file)) + ")";
    }
    o->error = nx::dup_string(error);
}

/// qBittorrent-style flag letters for a peer.
std::string peer_flags(const lt::peer_info &p) {
    using pi = lt::peer_info;
    std::string f;
    auto add = [&f](char c) {
        if (!f.empty()) f.push_back(' ');
        f.push_back(c);
    };
    bool interesting = bool(p.flags & pi::interesting);
    bool choked = bool(p.flags & pi::choked);
    bool remote_interested = bool(p.flags & pi::remote_interested);
    bool remote_choked = bool(p.flags & pi::remote_choked);
    if (interesting) add(remote_choked ? 'd' : 'D');
    if (remote_interested) add(choked ? 'u' : 'U');
    if (!remote_choked && !interesting) add('K');
    if (!choked && !remote_interested) add('?');
    if (p.flags & pi::optimistic_unchoke) add('O');
    if (p.flags & pi::snubbed) add('S');
    if (!(p.flags & pi::outgoing_connection)) add('I');
    if (p.source & pi::dht) add('H');
    if (p.source & pi::pex) add('X');
    if (p.source & pi::lsd) add('L');
    if (p.flags & (pi::rc4_encrypted | pi::plaintext_encrypted)) add('E');
    if (p.flags & pi::utp_socket) add('P');
    return f;
}

int64_t to_unix(lt::time_point32 tp) {
    if (tp == (lt::time_point32::min)()) return 0;
    auto delta = std::chrono::duration_cast<std::chrono::seconds>(tp - lt::clock_type::now()).count();
    return static_cast<int64_t>(std::time(nullptr)) + static_cast<int64_t>(delta);
}

void fill_tracker(const lt::announce_entry &ae, nx_tracker_info *o) {
    std::memset(o, 0, sizeof(*o));
    o->url = nx::dup_string(ae.url);
    o->tier = ae.tier;
    o->scrape_complete = -1;
    o->scrape_incomplete = -1;
    o->scrape_downloaded = -1;
    bool any_enabled = false, working = false, updating = false, failed = false;
    std::string message;
    int64_t next = 0;
    int fails = 0;
    for (auto const &ep : ae.endpoints) {
        if (!ep.enabled) continue;
        any_enabled = true;
        for (auto const &aih : ep.info_hashes) {
            if (aih.updating) updating = true;
            else if (aih.fails > 0) failed = true;
            else if (aih.start_sent) working = true;
            if (aih.fails > fails) fails = aih.fails;
            if (message.empty()) {
                if (!aih.message.empty()) message = aih.message;
                else if (aih.last_error) message = aih.last_error.message();
            }
            if (aih.scrape_complete > o->scrape_complete) o->scrape_complete = aih.scrape_complete;
            if (aih.scrape_incomplete > o->scrape_incomplete) o->scrape_incomplete = aih.scrape_incomplete;
            if (aih.scrape_downloaded > o->scrape_downloaded) o->scrape_downloaded = aih.scrape_downloaded;
            int64_t n = to_unix(aih.next_announce);
            if (n > 0 && (next == 0 || n < next)) next = n;
        }
    }
    if (!ae.endpoints.empty() && !any_enabled) o->status = NX_TRACKER_DISABLED;
    else if (working) o->status = NX_TRACKER_WORKING;
    else if (updating) o->status = NX_TRACKER_UPDATING;
    else if (failed) o->status = NX_TRACKER_ERROR;
    else o->status = NX_TRACKER_NOT_CONTACTED;
    o->message = nx::dup_string(message);
    o->next_announce = next;
    o->fails = fails;
}

void free_file_fields(nx_file_info *f) {
    std::free(f->path);
    f->path = nullptr;
}

}  // namespace

namespace nx {

int fill_metadata(const lt::torrent_info &ti, const std::vector<lt::announce_entry> &trackers,
                  const std::vector<std::string> &web_seeds, nx_metadata *out) {
    std::memset(out, 0, sizeof(*out));
    const auto &fs = ti.files();
    const lt::info_hash_t ih = ti.info_hashes();
    out->name = dup_string(ti.name());
    copy_hash(out->info_hash_v1, hex_v1(ih));
    copy_hash(out->info_hash_v2, hex_v2(ih));
    out->protocol_version = (ih.has_v1() && ih.has_v2()) ? NX_PROTOCOL_HYBRID : (ih.has_v2() ? NX_PROTOCOL_V2 : NX_PROTOCOL_V1);
    out->piece_length = ti.piece_length();
    out->piece_count = ti.num_pieces();
    out->is_private = ti.priv() ? 1 : 0;
    out->comment = dup_string(ti.comment());
    out->creator = dup_string(ti.creator());
    out->creation_date = static_cast<int64_t>(ti.creation_date());

    const int n = fs.num_files();
    out->files = static_cast<nx_file_info *>(std::calloc(n > 0 ? static_cast<size_t>(n) : 1, sizeof(nx_file_info)));
    if (out->files == nullptr) return NX_ERR_INTERNAL;
    out->file_count = static_cast<size_t>(n);
    int64_t total = 0;
    for (auto i : fs.file_range()) {
        nx_file_info &f = out->files[static_cast<int>(i)];
        f.path = dup_string(fs.file_path(i));
        f.size = fs.file_size(i);
        f.offset = fs.file_offset(i);
        f.priority = 4;
        f.is_pad = fs.pad_file_at(i) ? 1 : 0;
        f.is_symlink = (fs.file_flags(i) & lt::file_storage::flag_symlink) ? 1 : 0;
        if (!f.is_pad) total += f.size;
    }
    out->total_size = total;

    size_t tc = trackers.size();
    out->tracker_urls = static_cast<char **>(std::calloc(tc > 0 ? tc : 1, sizeof(char *)));
    out->tracker_tiers = static_cast<int *>(std::calloc(tc > 0 ? tc : 1, sizeof(int)));
    if (out->tracker_urls == nullptr || out->tracker_tiers == nullptr) return NX_ERR_INTERNAL;
    out->tracker_count = tc;
    for (size_t i = 0; i < tc; ++i) {
        out->tracker_urls[i] = dup_string(trackers[i].url);
        out->tracker_tiers[i] = trackers[i].tier;
    }
    size_t wc = web_seeds.size();
    out->web_seeds = static_cast<char **>(std::calloc(wc > 0 ? wc : 1, sizeof(char *)));
    if (out->web_seeds == nullptr) return NX_ERR_INTERNAL;
    out->web_seed_count = wc;
    for (size_t i = 0; i < wc; ++i) out->web_seeds[i] = dup_string(web_seeds[i]);
    return NX_OK;
}

}  // namespace nx

extern "C" {

int nx_torrent_get_status(nx_session *s, const char *ih, nx_torrent_status *out) {
    if (out == nullptr) return NX_ERR_INVALID_ARGUMENT;
    std::memset(out, 0, sizeof(*out));
    return nx::guarded(nullptr, 0, [&]() -> int {
        lt::torrent_handle h;
        if (!nx::find_handle(s, ih, h)) return NX_ERR_NOT_FOUND;
        fill_status(s, h.status(kStatusFlags), out);
        return NX_OK;
    });
}

void nx_torrent_status_free_fields(nx_torrent_status *st) {
    if (st == nullptr) return;
    std::free(st->name);
    std::free(st->save_path);
    std::free(st->error);
    st->name = st->save_path = st->error = nullptr;
}

int nx_session_get_all_status(nx_session *s, nx_torrent_status **out, size_t *out_count) {
    if (s == nullptr || out == nullptr || out_count == nullptr) return NX_ERR_INVALID_ARGUMENT;
    *out = nullptr;
    *out_count = 0;
    return nx::guarded(nullptr, 0, [&]() -> int {
        std::vector<lt::torrent_status> all =
            s->ses.get_torrent_status([](const lt::torrent_status &) { return true; }, kStatusFlags);
        if (all.empty()) return NX_OK;
        auto *arr = static_cast<nx_torrent_status *>(std::calloc(all.size(), sizeof(nx_torrent_status)));
        if (arr == nullptr) return NX_ERR_INTERNAL;
        for (size_t i = 0; i < all.size(); ++i) fill_status(s, all[i], &arr[i]);
        *out = arr;
        *out_count = all.size();
        return NX_OK;
    });
}

void nx_torrent_status_array_free(nx_torrent_status *statuses, size_t count) {
    if (statuses == nullptr) return;
    for (size_t i = 0; i < count; ++i) nx_torrent_status_free_fields(&statuses[i]);
    std::free(statuses);
}

int nx_torrent_get_files(nx_session *s, const char *ih, nx_file_info **out, size_t *out_count) {
    if (out == nullptr || out_count == nullptr) return NX_ERR_INVALID_ARGUMENT;
    *out = nullptr;
    *out_count = 0;
    return nx::guarded(nullptr, 0, [&]() -> int {
        lt::torrent_handle h;
        if (!nx::find_handle(s, ih, h)) return NX_ERR_NOT_FOUND;
        auto ti = h.torrent_file();
        if (!ti) return NX_ERR_NO_METADATA;
        const auto &fs = ti->files();
        std::vector<std::int64_t> progress;
        h.file_progress(progress);
        std::vector<lt::download_priority_t> prios = h.get_file_priorities();
        const int n = fs.num_files();
        if (n == 0) return NX_OK;
        auto *arr = static_cast<nx_file_info *>(std::calloc(static_cast<size_t>(n), sizeof(nx_file_info)));
        if (arr == nullptr) return NX_ERR_INTERNAL;
        for (auto i : fs.file_range()) {
            int idx = static_cast<int>(i);
            nx_file_info &f = arr[idx];
            f.path = nx::dup_string(fs.file_path(i));
            f.size = fs.file_size(i);
            f.offset = fs.file_offset(i);
            f.priority = idx < static_cast<int>(prios.size()) ? static_cast<int>(static_cast<std::uint8_t>(prios[idx])) : 4;
            f.downloaded = idx < static_cast<int>(progress.size()) ? progress[idx] : 0;
            f.is_pad = fs.pad_file_at(i) ? 1 : 0;
            f.is_symlink = (fs.file_flags(i) & lt::file_storage::flag_symlink) ? 1 : 0;
        }
        *out = arr;
        *out_count = static_cast<size_t>(n);
        return NX_OK;
    });
}

void nx_file_info_array_free(nx_file_info *files, size_t count) {
    if (files == nullptr) return;
    for (size_t i = 0; i < count; ++i) free_file_fields(&files[i]);
    std::free(files);
}

int nx_torrent_get_peers(nx_session *s, const char *ih, nx_peer_info **out, size_t *out_count) {
    if (out == nullptr || out_count == nullptr) return NX_ERR_INVALID_ARGUMENT;
    *out = nullptr;
    *out_count = 0;
    return nx::guarded(nullptr, 0, [&]() -> int {
        using pi = lt::peer_info;
        lt::torrent_handle h;
        if (!nx::find_handle(s, ih, h)) return NX_ERR_NOT_FOUND;
        std::vector<lt::peer_info> peers;
        h.get_peer_info(peers);
        if (peers.empty()) return NX_OK;
        auto *arr = static_cast<nx_peer_info *>(std::calloc(peers.size(), sizeof(nx_peer_info)));
        if (arr == nullptr) return NX_ERR_INTERNAL;
        for (size_t i = 0; i < peers.size(); ++i) {
            const lt::peer_info &p = peers[i];
            nx_peer_info &o = arr[i];
            o.ip = nx::dup_string(p.ip.address().to_string());
            o.port = p.ip.port();
            o.client = nx::dup_string(p.client);
            o.flags = nx::dup_string(peer_flags(p));
            int src = 0;
            if (p.source & pi::tracker) src |= NX_PEER_SOURCE_TRACKER;
            if (p.source & pi::dht) src |= NX_PEER_SOURCE_DHT;
            if (p.source & pi::pex) src |= NX_PEER_SOURCE_PEX;
            if (p.source & pi::lsd) src |= NX_PEER_SOURCE_LSD;
            if (p.source & pi::resume_data) src |= NX_PEER_SOURCE_RESUME;
            if (p.source & pi::incoming) src |= NX_PEER_SOURCE_INCOMING;
            o.source = src;
            if (p.connection_type & pi::web_seed) o.connection_type = NX_CONN_WEB_SEED;
            else if (p.connection_type & pi::http_seed) o.connection_type = NX_CONN_HTTP_SEED;
            else if (p.flags & pi::utp_socket) o.connection_type = NX_CONN_UTP;
            else o.connection_type = NX_CONN_TCP;
            o.is_encrypted = (p.flags & (pi::rc4_encrypted | pi::plaintext_encrypted)) ? 1 : 0;
            o.is_incoming = (p.flags & pi::outgoing_connection) ? 0 : 1;
            o.is_seed = (p.flags & pi::seed) ? 1 : 0;
            o.progress = static_cast<double>(p.progress);
            o.download_rate = p.payload_down_speed;
            o.upload_rate = p.payload_up_speed;
            o.total_download = p.total_download;
            o.total_upload = p.total_upload;
        }
        *out = arr;
        *out_count = peers.size();
        return NX_OK;
    });
}

void nx_peer_info_array_free(nx_peer_info *peers, size_t count) {
    if (peers == nullptr) return;
    for (size_t i = 0; i < count; ++i) {
        std::free(peers[i].ip);
        std::free(peers[i].client);
        std::free(peers[i].flags);
    }
    std::free(peers);
}

int nx_torrent_get_trackers(nx_session *s, const char *ih, nx_tracker_info **out, size_t *out_count) {
    if (out == nullptr || out_count == nullptr) return NX_ERR_INVALID_ARGUMENT;
    *out = nullptr;
    *out_count = 0;
    return nx::guarded(nullptr, 0, [&]() -> int {
        lt::torrent_handle h;
        if (!nx::find_handle(s, ih, h)) return NX_ERR_NOT_FOUND;
        std::vector<lt::announce_entry> trackers = h.trackers();
        if (trackers.empty()) return NX_OK;
        auto *arr = static_cast<nx_tracker_info *>(std::calloc(trackers.size(), sizeof(nx_tracker_info)));
        if (arr == nullptr) return NX_ERR_INTERNAL;
        for (size_t i = 0; i < trackers.size(); ++i) fill_tracker(trackers[i], &arr[i]);
        *out = arr;
        *out_count = trackers.size();
        return NX_OK;
    });
}

void nx_tracker_info_array_free(nx_tracker_info *trackers, size_t count) {
    if (trackers == nullptr) return;
    for (size_t i = 0; i < count; ++i) {
        std::free(trackers[i].url);
        std::free(trackers[i].message);
    }
    std::free(trackers);
}

int nx_torrent_get_pieces(nx_session *s, const char *ih, nx_piece_info *out) {
    if (out == nullptr) return NX_ERR_INVALID_ARGUMENT;
    std::memset(out, 0, sizeof(*out));
    return nx::guarded(nullptr, 0, [&]() -> int {
        lt::torrent_handle h;
        if (!nx::find_handle(s, ih, h)) return NX_ERR_NOT_FOUND;
        lt::torrent_status st = h.status(lt::torrent_handle::query_pieces);
        if (!st.has_metadata) return NX_ERR_NO_METADATA;
        const int count = st.pieces.size();
        out->piece_count = count;
        size_t bytes = static_cast<size_t>((count + 7) / 8);
        out->have = static_cast<uint8_t *>(std::calloc(bytes > 0 ? bytes : 1, 1));
        if (out->have == nullptr) return NX_ERR_INTERNAL;
        out->have_len = bytes;
        for (int i = 0; i < count; ++i)
            if (st.pieces.get_bit(lt::piece_index_t{i})) out->have[i / 8] |= static_cast<uint8_t>(0x80u >> (i % 8));

        std::vector<lt::partial_piece_info> queue;
        h.get_download_queue(queue);
        if (!queue.empty()) {
            out->downloading = static_cast<int *>(std::calloc(queue.size(), sizeof(int)));
            if (out->downloading == nullptr) return NX_ERR_INTERNAL;
            for (size_t i = 0; i < queue.size(); ++i) out->downloading[i] = static_cast<int>(queue[i].piece_index);
            out->downloading_count = queue.size();
        }
        std::vector<int> avail;
        h.piece_availability(avail);
        if (!avail.empty()) {
            out->availability = static_cast<int *>(std::calloc(avail.size(), sizeof(int)));
            if (out->availability == nullptr) return NX_ERR_INTERNAL;
            std::memcpy(out->availability, avail.data(), avail.size() * sizeof(int));
            out->availability_count = avail.size();
        }
        return NX_OK;
    });
}

void nx_piece_info_free_fields(nx_piece_info *info) {
    if (info == nullptr) return;
    std::free(info->have);
    std::free(info->downloading);
    std::free(info->availability);
    info->have = nullptr;
    info->downloading = nullptr;
    info->availability = nullptr;
}

int nx_torrent_get_metadata(nx_session *s, const char *ih, nx_metadata *out, char *err, size_t err_len) {
    if (out == nullptr) return NX_ERR_INVALID_ARGUMENT;
    std::memset(out, 0, sizeof(*out));
    return nx::guarded(err, err_len, [&]() -> int {
        lt::torrent_handle h;
        if (!nx::find_handle(s, ih, h)) return NX_ERR_NOT_FOUND;
        auto ti = h.torrent_file();
        if (!ti) {
            nx::set_error(err, err_len, "metadata not available");
            return NX_ERR_NO_METADATA;
        }
        std::vector<std::string> seeds;
        for (auto const &u : h.url_seeds()) seeds.push_back(u);
        int rc = nx::fill_metadata(*ti, h.trackers(), seeds, out);
        if (rc != NX_OK) nx_metadata_free_fields(out);
        return rc;
    });
}

int nx_parse_torrent_bytes(const uint8_t *data, size_t len, nx_metadata *out, char *err, size_t err_len) {
    if (data == nullptr || len == 0 || out == nullptr) return NX_ERR_INVALID_ARGUMENT;
    std::memset(out, 0, sizeof(*out));
    return nx::guarded(err, err_len, [&]() -> int {
        lt::add_torrent_params atp;
        try {
            atp = lt::load_torrent_buffer(
                lt::span<char const>(reinterpret_cast<const char *>(data), static_cast<std::ptrdiff_t>(len)));
        } catch (const lt::system_error &e) {
            nx::set_error(err, err_len, e.code().message());
            return NX_ERR_PARSE;
        }
        if (!atp.ti) return NX_ERR_PARSE;
        std::vector<lt::announce_entry> trackers;
        for (size_t i = 0; i < atp.trackers.size(); ++i) {
            lt::announce_entry ae(atp.trackers[i]);
            ae.tier = static_cast<std::uint8_t>(i < atp.tracker_tiers.size() ? atp.tracker_tiers[i] : 0);
            trackers.push_back(ae);
        }
        for (auto const &ae : atp.ti->trackers()) trackers.push_back(ae);
        std::vector<std::string> seeds = atp.url_seeds;
        for (auto const &ws : atp.ti->web_seeds()) seeds.push_back(ws.url);
        int rc = nx::fill_metadata(*atp.ti, trackers, seeds, out);
        if (rc != NX_OK) nx_metadata_free_fields(out);
        return rc;
    });
}

void nx_metadata_free_fields(nx_metadata *m) {
    if (m == nullptr) return;
    std::free(m->name);
    std::free(m->comment);
    std::free(m->creator);
    if (m->files != nullptr) {
        for (size_t i = 0; i < m->file_count; ++i) free_file_fields(&m->files[i]);
        std::free(m->files);
    }
    if (m->tracker_urls != nullptr) {
        for (size_t i = 0; i < m->tracker_count; ++i) std::free(m->tracker_urls[i]);
        std::free(m->tracker_urls);
    }
    std::free(m->tracker_tiers);
    if (m->web_seeds != nullptr) {
        for (size_t i = 0; i < m->web_seed_count; ++i) std::free(m->web_seeds[i]);
        std::free(m->web_seeds);
    }
    std::memset(m, 0, sizeof(*m));
}

}  // extern "C"
