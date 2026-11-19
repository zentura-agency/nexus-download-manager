// Alert waiting and conversion into plain C structs.
#include "nx_internal.hpp"

#include <libtorrent/alert_types.hpp>
#include <libtorrent/write_resume_data.hpp>

namespace {

nx_alert make_alert(int type, const std::string &hash, const std::string &message) {
    nx_alert a;
    std::memset(&a, 0, sizeof(a));
    a.type = type;
    nx::copy_hash(a.info_hash, hash);
    a.message = nx::dup_string(message);
    return a;
}

std::string torrent_key(nx_session *s, const lt::alert *a) {
    if (auto *ta = dynamic_cast<const lt::torrent_alert *>(a)) return nx::key_for(s, ta->handle);
    return std::string();
}

/// Converts one libtorrent alert. Returns false for alerts the bridge does not forward.
bool convert(nx_session *s, lt::alert *a, nx_alert &out) {
    using namespace lt;
    if (auto *x = alert_cast<metadata_received_alert>(a)) {
        out = make_alert(NX_ALERT_METADATA_RECEIVED, torrent_key(s, x), x->message());
    } else if (auto *x = alert_cast<torrent_finished_alert>(a)) {
        out = make_alert(NX_ALERT_TORRENT_FINISHED, torrent_key(s, x), x->message());
    } else if (auto *x = alert_cast<state_changed_alert>(a)) {
        out = make_alert(NX_ALERT_STATE_CHANGED, torrent_key(s, x), x->message());
        out.int_value = static_cast<int>(x->state);
        out.int_value2 = static_cast<int>(x->prev_state);
    } else if (auto *x = alert_cast<save_resume_data_alert>(a)) {
        out = make_alert(NX_ALERT_SAVE_RESUME_DATA, torrent_key(s, x), x->message());
        std::vector<char> buf = write_resume_data_buf(x->params);
        out.data = nx::dup_bytes(buf.data(), buf.size());
        out.data_len = out.data != nullptr ? buf.size() : 0;
        if (out.data == nullptr) out.type = NX_ALERT_SAVE_RESUME_DATA_FAILED;
    } else if (auto *x = alert_cast<save_resume_data_failed_alert>(a)) {
        out = make_alert(NX_ALERT_SAVE_RESUME_DATA_FAILED, torrent_key(s, x), x->error.message());
    } else if (auto *x = alert_cast<torrent_error_alert>(a)) {
        out = make_alert(NX_ALERT_TORRENT_ERROR, torrent_key(s, x), x->error.message());
        out.str_value = nx::dup_string(x->filename());
    } else if (auto *x = alert_cast<file_error_alert>(a)) {
        out = make_alert(NX_ALERT_FILE_ERROR, torrent_key(s, x),
                         x->error.message() + " (" + operation_name(x->op) + ")");
        out.str_value = nx::dup_string(x->filename());
    } else if (auto *x = alert_cast<tracker_error_alert>(a)) {
        std::string reason = x->failure_reason();
        out = make_alert(NX_ALERT_TRACKER_ERROR, torrent_key(s, x), reason.empty() ? x->error.message() : reason);
        out.str_value = nx::dup_string(x->tracker_url());
        out.int_value = x->times_in_row;
    } else if (auto *x = alert_cast<tracker_warning_alert>(a)) {
        out = make_alert(NX_ALERT_TRACKER_WARNING, torrent_key(s, x), x->warning_message());
        out.str_value = nx::dup_string(x->tracker_url());
    } else if (auto *x = alert_cast<tracker_reply_alert>(a)) {
        out = make_alert(NX_ALERT_TRACKER_REPLY, torrent_key(s, x), x->message());
        out.str_value = nx::dup_string(x->tracker_url());
        out.int_value = x->num_peers;
    } else if (auto *x = alert_cast<tracker_announce_alert>(a)) {
        out = make_alert(NX_ALERT_TRACKER_ANNOUNCE, torrent_key(s, x), x->message());
        out.str_value = nx::dup_string(x->tracker_url());
    } else if (auto *x = alert_cast<listen_succeeded_alert>(a)) {
        out = make_alert(NX_ALERT_LISTEN_SUCCEEDED, std::string(), x->message());
        out.str_value = nx::dup_string(lt::address(x->address).to_string());
        out.int_value = x->port;
        out.int_value2 = static_cast<int>(x->socket_type);
    } else if (auto *x = alert_cast<listen_failed_alert>(a)) {
        out = make_alert(NX_ALERT_LISTEN_FAILED, std::string(), x->error.message());
        out.str_value = nx::dup_string(x->listen_interface());
        out.int_value = x->port;
        out.int_value2 = static_cast<int>(x->socket_type);
    } else if (auto *x = alert_cast<torrent_removed_alert>(a)) {
        out = make_alert(NX_ALERT_TORRENT_REMOVED, nx::canonical(x->info_hashes), x->message());
    } else if (auto *x = alert_cast<torrent_deleted_alert>(a)) {
        out = make_alert(NX_ALERT_TORRENT_DELETED, nx::canonical(x->info_hashes), x->message());
    } else if (auto *x = alert_cast<torrent_delete_failed_alert>(a)) {
        out = make_alert(NX_ALERT_TORRENT_DELETE_FAILED, nx::canonical(x->info_hashes), x->error.message());
    } else if (auto *x = alert_cast<add_torrent_alert>(a)) {
        if (!x->error) return false;
        out = make_alert(NX_ALERT_ADD_TORRENT_FAILED, nx::canonical(x->params.info_hashes), x->error.message());
    } else if (auto *x = alert_cast<hash_failed_alert>(a)) {
        out = make_alert(NX_ALERT_HASH_FAILED, torrent_key(s, x), x->message());
        out.int_value = static_cast<int>(x->piece_index);
    } else if (auto *x = alert_cast<performance_alert>(a)) {
        out = make_alert(NX_ALERT_PERFORMANCE_WARNING, torrent_key(s, x), x->message());
        out.int_value = static_cast<int>(x->warning_code);
    } else if (auto *x = alert_cast<dht_bootstrap_alert>(a)) {
        out = make_alert(NX_ALERT_DHT_BOOTSTRAP, std::string(), x->message());
    } else if (auto *x = alert_cast<torrent_paused_alert>(a)) {
        out = make_alert(NX_ALERT_TORRENT_PAUSED, torrent_key(s, x), x->message());
    } else if (auto *x = alert_cast<torrent_resumed_alert>(a)) {
        out = make_alert(NX_ALERT_TORRENT_RESUMED, torrent_key(s, x), x->message());
    } else if (auto *x = alert_cast<torrent_checked_alert>(a)) {
        out = make_alert(NX_ALERT_TORRENT_CHECKED, torrent_key(s, x), x->message());
    } else if (auto *x = alert_cast<session_stats_alert>(a)) {
        out = make_alert(NX_ALERT_SESSION_STATS, std::string(), "session stats");
        auto counters = x->counters();
        if (s->dht_nodes_metric >= 0 && s->dht_nodes_metric < static_cast<int>(counters.size()))
            out.int_value = static_cast<int>(counters[s->dht_nodes_metric]);
        if (s->peers_metric >= 0 && s->peers_metric < static_cast<int>(counters.size()))
            out.int_value2 = static_cast<int>(counters[s->peers_metric]);
    } else {
        return false;
    }
    return true;
}

void free_alert_fields(nx_alert &a) {
    std::free(a.message);
    std::free(a.str_value);
    std::free(a.data);
    a.message = nullptr;
    a.str_value = nullptr;
    a.data = nullptr;
}

}  // namespace

extern "C" {

int nx_session_wait_for_alert(nx_session *session, int timeout_ms) {
    if (session == nullptr) return 0;
    try {
        return session->ses.wait_for_alert(lt::milliseconds(timeout_ms < 0 ? 0 : timeout_ms)) != nullptr ? 1 : 0;
    } catch (...) {
        return 0;
    }
}

int nx_session_pop_alerts(nx_session *session, nx_alert **out, size_t *out_count) {
    if (session == nullptr || out == nullptr || out_count == nullptr) return NX_ERR_INVALID_ARGUMENT;
    *out = nullptr;
    *out_count = 0;
    std::vector<nx_alert> converted;
    int rc = nx::guarded(nullptr, 0, [&]() -> int {
        std::vector<lt::alert *> alerts;
        session->ses.pop_alerts(&alerts);
        converted.reserve(alerts.size());
        for (lt::alert *a : alerts) {
            nx_alert item;
            std::memset(&item, 0, sizeof(item));
            try {
                if (convert(session, a, item)) converted.push_back(item);
            } catch (...) {
                free_alert_fields(item);
            }
        }
        return NX_OK;
    });
    if (rc != NX_OK || converted.empty()) {
        for (auto &a : converted) free_alert_fields(a);
        return rc;
    }
    auto *arr = static_cast<nx_alert *>(std::calloc(converted.size(), sizeof(nx_alert)));
    if (arr == nullptr) {
        for (auto &a : converted) free_alert_fields(a);
        return NX_ERR_INTERNAL;
    }
    std::memcpy(arr, converted.data(), converted.size() * sizeof(nx_alert));
    *out = arr;
    *out_count = converted.size();
    return NX_OK;
}

void nx_alert_array_free(nx_alert *alerts, size_t count) {
    if (alerts == nullptr) return;
    for (size_t i = 0; i < count; ++i) free_alert_fields(alerts[i]);
    std::free(alerts);
}

}  // extern "C"
