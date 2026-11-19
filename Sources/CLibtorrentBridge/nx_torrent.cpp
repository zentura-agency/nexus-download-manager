// Adding torrents and per-torrent control.
#include "nx_internal.hpp"

#include <libtorrent/announce_entry.hpp>
#include <libtorrent/bencode.hpp>
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/error_code.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/write_resume_data.hpp>

#include <iterator>

namespace {

int limit_or_unlimited(int v) { return v > 0 ? v : -1; }

void apply_add_flags(lt::add_torrent_params &atp, int flags) {
    using namespace lt;
    atp.flags &= ~(torrent_flags::paused | torrent_flags::auto_managed | torrent_flags::sequential_download |
                   torrent_flags::default_dont_download);
    if (flags & NX_ADD_PAUSED) atp.flags |= torrent_flags::paused;
    if (flags & NX_ADD_AUTO_MANAGED) atp.flags |= torrent_flags::auto_managed;
    if (flags & NX_ADD_SEQUENTIAL) atp.flags |= torrent_flags::sequential_download;
    if (flags & NX_ADD_DONT_DOWNLOAD) atp.flags |= torrent_flags::default_dont_download;
}

/// Shared tail of every add: applies parameters, adds synchronously and registers the handle.
int add_common(nx_session *s, lt::add_torrent_params &atp, const nx_add_params *p, bool from_resume,
               nx_add_result *out, char *err, size_t err_len) {
    if (p != nullptr) {
        if (p->save_path != nullptr && *p->save_path != '\0') atp.save_path = p->save_path;
        if (!from_resume) {
            apply_add_flags(atp, p->flags);
            if (p->file_priorities != nullptr && p->file_priorities_count > 0) {
                atp.file_priorities.clear();
                for (size_t i = 0; i < p->file_priorities_count; ++i) {
                    int v = p->file_priorities[i] > 7 ? 7 : p->file_priorities[i];
                    atp.file_priorities.push_back(lt::download_priority_t{static_cast<std::uint8_t>(v)});
                }
            }
            atp.download_limit = limit_or_unlimited(p->download_limit);
            atp.upload_limit = limit_or_unlimited(p->upload_limit);
            if (p->max_connections > 0) atp.max_connections = p->max_connections;
            atp.max_uploads = limit_or_unlimited(p->max_uploads);
        }
    }
    if (atp.save_path.empty()) {
        nx::set_error(err, err_len, "missing save path");
        return NX_ERR_INVALID_ARGUMENT;
    }
    atp.flags |= lt::torrent_flags::duplicate_is_error;

    lt::error_code ec;
    lt::torrent_handle h = s->ses.add_torrent(std::move(atp), ec);
    if (ec) {
        nx::set_error(err, err_len, ec.message());
        return ec == lt::errors::duplicate_torrent ? NX_ERR_DUPLICATE : NX_ERR_LIBTORRENT;
    }
    lt::info_hash_t ih = h.info_hashes();
    std::string key = nx::canonical(ih);
    {
        std::lock_guard<std::mutex> lock(s->mutex);
        s->torrents[key] = h;
        s->keys[h] = key;
    }
    if (out != nullptr) {
        nx::copy_hash(out->info_hash, key);
        nx::copy_hash(out->info_hash_v1, nx::hex_v1(ih));
        nx::copy_hash(out->info_hash_v2, nx::hex_v2(ih));
    }
    return NX_OK;
}

#define NX_WITH_HANDLE(session, ih, h)                 \
    lt::torrent_handle h;                              \
    if (!nx::find_handle((session), (ih), h)) return NX_ERR_NOT_FOUND;

}  // namespace

extern "C" {

int nx_add_magnet(nx_session *s, const char *uri, const nx_add_params *params, nx_add_result *out,
                  char *err, size_t err_len) {
    if (s == nullptr || uri == nullptr) return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(err, err_len, [&]() -> int {
        lt::error_code ec;
        lt::add_torrent_params atp = lt::parse_magnet_uri(uri, ec);
        if (ec) {
            nx::set_error(err, err_len, ec.message());
            return NX_ERR_PARSE;
        }
        return add_common(s, atp, params, false, out, err, err_len);
    });
}

int nx_add_torrent_bytes(nx_session *s, const uint8_t *data, size_t len, const nx_add_params *params,
                         nx_add_result *out, char *err, size_t err_len) {
    if (s == nullptr || data == nullptr || len == 0) return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(err, err_len, [&]() -> int {
        lt::add_torrent_params atp;
        try {
            atp = lt::load_torrent_buffer(
                lt::span<char const>(reinterpret_cast<const char *>(data), static_cast<std::ptrdiff_t>(len)));
        } catch (const lt::system_error &e) {
            nx::set_error(err, err_len, e.code().message());
            return NX_ERR_PARSE;
        }
        return add_common(s, atp, params, false, out, err, err_len);
    });
}

int nx_add_resume_data(nx_session *s, const uint8_t *data, size_t len, const nx_add_params *params,
                       nx_add_result *out, char *err, size_t err_len) {
    if (s == nullptr || data == nullptr || len == 0) return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(err, err_len, [&]() -> int {
        lt::error_code ec;
        lt::add_torrent_params atp = lt::read_resume_data(
            lt::span<char const>(reinterpret_cast<const char *>(data), static_cast<std::ptrdiff_t>(len)), ec);
        if (ec) {
            nx::set_error(err, err_len, ec.message());
            return NX_ERR_PARSE;
        }
        return add_common(s, atp, params, true, out, err, err_len);
    });
}

int nx_torrent_pause(nx_session *s, const char *ih) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        h.unset_flags(lt::torrent_flags::auto_managed);
        h.pause();
        return NX_OK;
    });
}

int nx_torrent_resume(nx_session *s, const char *ih) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        h.set_flags(lt::torrent_flags::auto_managed);
        h.resume();
        return NX_OK;
    });
}

int nx_torrent_remove(nx_session *s, const char *ih, int delete_files) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        {
            std::lock_guard<std::mutex> lock(s->mutex);
            s->torrents.erase(ih);
            s->keys.erase(h);
        }
        s->ses.remove_torrent(h, delete_files ? lt::session::delete_files : lt::remove_flags_t{});
        return NX_OK;
    });
}

int nx_torrent_force_recheck(nx_session *s, const char *ih) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        h.force_recheck();
        return NX_OK;
    });
}

int nx_torrent_force_reannounce(nx_session *s, const char *ih) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        h.force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval);
        auto ti = h.torrent_file();
        bool is_private = ti && ti->priv();
        if (!is_private) h.force_dht_announce();
        return NX_OK;
    });
}

int nx_torrent_set_file_priorities(nx_session *s, const char *ih, const uint8_t *priorities, size_t count) {
    if (priorities == nullptr && count > 0) return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        std::vector<lt::download_priority_t> v;
        v.reserve(count);
        for (size_t i = 0; i < count; ++i) {
            int p = priorities[i] > 7 ? 7 : priorities[i];
            v.push_back(lt::download_priority_t{static_cast<std::uint8_t>(p)});
        }
        h.prioritize_files(v);
        return NX_OK;
    });
}

int nx_torrent_set_sequential(nx_session *s, const char *ih, int enabled) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        if (enabled) h.set_flags(lt::torrent_flags::sequential_download);
        else h.unset_flags(lt::torrent_flags::sequential_download);
        return NX_OK;
    });
}

int nx_torrent_set_limits(nx_session *s, const char *ih, int download_limit, int upload_limit) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        h.set_download_limit(limit_or_unlimited(download_limit));
        h.set_upload_limit(limit_or_unlimited(upload_limit));
        return NX_OK;
    });
}

int nx_torrent_set_max_connections(nx_session *s, const char *ih, int max_connections) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        h.set_max_connections(max_connections > 0 ? max_connections : -1);
        return NX_OK;
    });
}

int nx_torrent_set_max_uploads(nx_session *s, const char *ih, int max_uploads) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        h.set_max_uploads(limit_or_unlimited(max_uploads));
        return NX_OK;
    });
}

int nx_torrent_queue_move(nx_session *s, const char *ih, int move) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        switch (move) {
        case NX_QUEUE_UP: h.queue_position_up(); break;
        case NX_QUEUE_DOWN: h.queue_position_down(); break;
        case NX_QUEUE_TOP: h.queue_position_top(); break;
        case NX_QUEUE_BOTTOM: h.queue_position_bottom(); break;
        default: return NX_ERR_INVALID_ARGUMENT;
        }
        return NX_OK;
    });
}

int nx_torrent_add_tracker(nx_session *s, const char *ih, const char *url, int tier, char *err, size_t err_len) {
    if (url == nullptr || *url == '\0') return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(err, err_len, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        auto ti = h.torrent_file();
        if (ti && ti->priv()) {
            nx::set_error(err, err_len, "trackers cannot be added to private torrents");
            return NX_ERR_INVALID_ARGUMENT;
        }
        lt::announce_entry ae(url);
        ae.tier = static_cast<std::uint8_t>(tier < 0 ? 0 : (tier > 255 ? 255 : tier));
        h.add_tracker(ae);
        return NX_OK;
    });
}

int nx_torrent_connect_peer(nx_session *s, const char *ih, const char *ip, int port, char *err, size_t err_len) {
    if (ip == nullptr || port <= 0 || port > 65535) return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(err, err_len, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        lt::error_code ec;
        lt::address addr = lt::make_address(ip, ec);
        if (ec) {
            nx::set_error(err, err_len, ec.message());
            return NX_ERR_INVALID_ARGUMENT;
        }
        h.connect_peer(lt::tcp::endpoint(addr, static_cast<std::uint16_t>(port)));
        return NX_OK;
    });
}

int nx_torrent_clear_peers(nx_session *s, const char *ih) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        h.clear_peers();
        return NX_OK;
    });
}

int nx_torrent_save_resume_data(nx_session *s, const char *ih) {
    return nx::guarded(nullptr, 0, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        h.save_resume_data(lt::torrent_handle::flush_disk_cache | lt::torrent_handle::save_info_dict);
        return NX_OK;
    });
}

int nx_torrent_export_torrent(nx_session *s, const char *ih, uint8_t **out_data, size_t *out_len, char *err,
                              size_t err_len) {
    if (out_data == nullptr || out_len == nullptr) return NX_ERR_INVALID_ARGUMENT;
    *out_data = nullptr;
    *out_len = 0;
    return nx::guarded(err, err_len, [&]() -> int {
        NX_WITH_HANDLE(s, ih, h);
        std::shared_ptr<const lt::torrent_info> ti = h.torrent_file_with_hashes();
        if (!ti) ti = h.torrent_file();
        if (!ti || !ti->is_valid()) {
            nx::set_error(err, err_len, "metadata not available");
            return NX_ERR_NO_METADATA;
        }
        std::vector<char> buf;
        try {
            // Preserves the original info dictionary byte-for-byte (same info-hash).
            lt::add_torrent_params atp;
            atp.ti = std::make_shared<lt::torrent_info>(*ti);
            for (auto const &ae : h.trackers()) {
                atp.trackers.push_back(ae.url);
                atp.tracker_tiers.push_back(ae.tier);
            }
            for (auto const &u : h.url_seeds()) atp.url_seeds.push_back(u);
            buf = lt::write_torrent_file_buf(atp, lt::write_flags::allow_missing_piece_layer);
        } catch (...) {
            buf.clear();
            lt::create_torrent ct(*ti);
            lt::bencode(std::back_inserter(buf), ct.generate());
        }
        if (buf.empty()) return NX_ERR_INTERNAL;
        *out_data = nx::dup_bytes(buf.data(), buf.size());
        if (*out_data == nullptr) return NX_ERR_INTERNAL;
        *out_len = buf.size();
        return NX_OK;
    });
}

}  // extern "C"
