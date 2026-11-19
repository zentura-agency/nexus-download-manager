// Session lifecycle, settings and session-level queries.
#include "nx_internal.hpp"

#include <libtorrent/address.hpp>
#include <libtorrent/extensions/smart_ban.hpp>
#include <libtorrent/extensions/ut_metadata.hpp>
#include <libtorrent/extensions/ut_pex.hpp>
#include <libtorrent/ip_filter.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/session_stats.hpp>
#include <libtorrent/settings_pack.hpp>

namespace {

const char *kDefaultListen = "0.0.0.0:6881,[::]:6881";
const char *kBootstrapNodes =
    "dht.libtorrent.org:25401,router.bittorrent.com:6881,router.utorrent.com:6881,dht.transmissionbt.com:6881";

std::string str_or(const char *s, const char *fallback) {
    return (s != nullptr && *s != '\0') ? std::string(s) : std::string(fallback);
}

lt::settings_pack make_pack(const nx_session_config *c) {
    using sp = lt::settings_pack;
    sp p;
    p.set_str(sp::listen_interfaces, str_or(c->listen_interfaces, kDefaultListen));
    p.set_str(sp::user_agent, "Nexus/1.0");
    p.set_str(sp::peer_fingerprint, "-NX1000-");
    p.set_bool(sp::enable_dht, c->enable_dht != 0);
    p.set_bool(sp::enable_lsd, c->enable_lsd != 0);
    p.set_bool(sp::enable_upnp, c->enable_upnp != 0);
    p.set_bool(sp::enable_natpmp, c->enable_natpmp != 0);
    p.set_str(sp::dht_bootstrap_nodes, c->dht_bootstrap ? kBootstrapNodes : "");

    switch (c->encryption) {
    case NX_ENC_FORCED:
        p.set_int(sp::out_enc_policy, sp::pe_forced);
        p.set_int(sp::in_enc_policy, sp::pe_forced);
        p.set_int(sp::allowed_enc_level, sp::pe_rc4);
        break;
    case NX_ENC_DISABLED:
        p.set_int(sp::out_enc_policy, sp::pe_disabled);
        p.set_int(sp::in_enc_policy, sp::pe_disabled);
        p.set_int(sp::allowed_enc_level, sp::pe_plaintext);
        break;
    default:
        p.set_int(sp::out_enc_policy, sp::pe_enabled);
        p.set_int(sp::in_enc_policy, sp::pe_enabled);
        p.set_int(sp::allowed_enc_level, sp::pe_both);
        break;
    }

    p.set_int(sp::download_rate_limit, c->download_rate_limit > 0 ? c->download_rate_limit : 0);
    p.set_int(sp::upload_rate_limit, c->upload_rate_limit > 0 ? c->upload_rate_limit : 0);
    if (c->connections_limit > 0) p.set_int(sp::connections_limit, c->connections_limit);
    // -1 = unlimited in libtorrent; 0 is a legitimate value ("none active").
    p.set_int(sp::active_downloads, c->active_downloads);
    p.set_int(sp::active_seeds, c->active_seeds);
    p.set_int(sp::active_limit, c->active_limit);
    p.set_bool(sp::anonymous_mode, c->anonymous_mode != 0);
    p.set_bool(sp::allow_multiple_connections_per_ip, c->allow_multiple_connections_per_ip != 0);
    p.set_bool(sp::enable_outgoing_utp, c->enable_utp != 0);
    p.set_bool(sp::enable_incoming_utp, c->enable_utp != 0);
    p.set_bool(sp::enable_outgoing_tcp, c->enable_tcp != 0);
    p.set_bool(sp::enable_incoming_tcp, c->enable_tcp != 0);
    if (c->min_reconnect_time > 0) p.set_int(sp::min_reconnect_time, c->min_reconnect_time);
    p.set_int(sp::alert_queue_size, 10000);
    p.set_int(sp::alert_mask,
              static_cast<int>(static_cast<std::uint32_t>(
                  lt::alert_category::error | lt::alert_category::status | lt::alert_category::storage |
                  lt::alert_category::tracker | lt::alert_category::performance_warning |
                  lt::alert_category::port_mapping | lt::alert_category::dht)));

    switch (c->proxy_type) {
    case NX_PROXY_HTTP:
    case NX_PROXY_SOCKS5: {
        bool auth = c->proxy_username != nullptr && *c->proxy_username != '\0';
        int type = c->proxy_type == NX_PROXY_HTTP ? (auth ? sp::http_pw : sp::http)
                                                  : (auth ? sp::socks5_pw : sp::socks5);
        p.set_int(sp::proxy_type, type);
        p.set_str(sp::proxy_hostname, str_or(c->proxy_host, ""));
        p.set_int(sp::proxy_port, c->proxy_port);
        p.set_str(sp::proxy_username, str_or(c->proxy_username, ""));
        p.set_str(sp::proxy_password, str_or(c->proxy_password, ""));
        p.set_bool(sp::proxy_peer_connections, true);
        p.set_bool(sp::proxy_tracker_connections, true);
        break;
    }
    default:
        p.set_int(sp::proxy_type, sp::none);
        break;
    }
    return p;
}

/// Peer-class filter. When local-network peers must obey the global limits, every address
/// belongs to the global class; otherwise private/loopback ranges go to the local class
/// (libtorrent's default, which is exempt from rate limits).
lt::ip_filter make_peer_class_filter(bool ignore_local_limits) {
    lt::ip_filter f;
    const auto global = 1u << static_cast<std::uint32_t>(lt::session::global_peer_class_id);
    const auto local = 1u << static_cast<std::uint32_t>(lt::session::local_peer_class_id);
    f.add_rule(lt::make_address("0.0.0.0"), lt::make_address("255.255.255.255"), global);
    f.add_rule(lt::make_address("::"), lt::make_address("ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"), global);
    if (ignore_local_limits) {
        const char *ranges[][2] = {
            {"10.0.0.0", "10.255.255.255"},     {"172.16.0.0", "172.31.255.255"},
            {"192.168.0.0", "192.168.255.255"}, {"169.254.0.0", "169.254.255.255"},
            {"127.0.0.0", "127.255.255.255"},   {"fe80::", "febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff"},
            {"fc00::", "fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"}, {"::1", "::1"},
        };
        for (auto &r : ranges) f.add_rule(lt::make_address(r[0]), lt::make_address(r[1]), local);
    }
    return f;
}

}  // namespace

extern "C" {

int nx_session_create(const nx_session_config *config, nx_session **out_session, char *err, size_t err_len) {
    if (config == nullptr || out_session == nullptr) {
        nx::set_error(err, err_len, "missing config");
        return NX_ERR_INVALID_ARGUMENT;
    }
    *out_session = nullptr;
    return nx::guarded(err, err_len, [&]() -> int {
        lt::session_params params;
        if (config->state != nullptr && config->state_len > 0) {
            try {
                params = lt::read_session_params(
                    lt::span<char const>(reinterpret_cast<const char *>(config->state),
                                         static_cast<std::ptrdiff_t>(config->state_len)),
                    lt::session::save_dht_state);
            } catch (...) {
                params = lt::session_params();  // corrupt state: start fresh
            }
        }
        params.settings = make_pack(config);
        params.extensions.clear();
        auto *s = new nx_session(std::move(params));
        try {
            s->ses.add_extension(&lt::create_ut_metadata_plugin);
            if (config->enable_pex) s->ses.add_extension(&lt::create_ut_pex_plugin);
            s->ses.add_extension(&lt::create_smart_ban_plugin);
            s->ses.set_peer_class_filter(make_peer_class_filter(config->ignore_limits_on_local_network != 0));
            s->dht_nodes_metric = lt::find_metric_idx("dht.dht_nodes");
            s->peers_metric = lt::find_metric_idx("peer.num_peers_connected");
        } catch (...) {
            delete s;
            throw;
        }
        *out_session = s;
        return NX_OK;
    });
}

int nx_session_apply_config(nx_session *session, const nx_session_config *config, char *err, size_t err_len) {
    if (session == nullptr || config == nullptr) return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(err, err_len, [&]() -> int {
        session->ses.apply_settings(make_pack(config));
        session->ses.set_peer_class_filter(make_peer_class_filter(config->ignore_limits_on_local_network != 0));
        return NX_OK;
    });
}

void nx_session_destroy(nx_session *session) {
    if (session == nullptr) return;
    try {
        delete session;
    } catch (...) {
        // Destructors must not throw across the C boundary; nothing else to do.
    }
}

int nx_session_save_state(nx_session *session, uint8_t **out_data, size_t *out_len, char *err, size_t err_len) {
    if (session == nullptr || out_data == nullptr || out_len == nullptr) return NX_ERR_INVALID_ARGUMENT;
    *out_data = nullptr;
    *out_len = 0;
    return nx::guarded(err, err_len, [&]() -> int {
        auto params = session->ses.session_state(lt::session::save_dht_state);
        std::vector<char> buf = lt::write_session_params_buf(params, lt::session::save_dht_state);
        if (!buf.empty()) {
            *out_data = nx::dup_bytes(buf.data(), buf.size());
            if (*out_data == nullptr) return NX_ERR_INTERNAL;
            *out_len = buf.size();
        }
        return NX_OK;
    });
}

int nx_session_listen_info(nx_session *session, int *out_is_listening, int *out_port) {
    if (session == nullptr) return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(nullptr, 0, [&]() -> int {
        if (out_is_listening != nullptr) *out_is_listening = session->ses.is_listening() ? 1 : 0;
        if (out_port != nullptr) *out_port = session->ses.listen_port();
        return NX_OK;
    });
}

int nx_session_post_stats(nx_session *session) {
    if (session == nullptr) return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(nullptr, 0, [&]() -> int {
        session->ses.post_session_stats();
        return NX_OK;
    });
}

int nx_session_set_paused(nx_session *session, int paused) {
    if (session == nullptr) return NX_ERR_INVALID_ARGUMENT;
    return nx::guarded(nullptr, 0, [&]() -> int {
        if (paused) session->ses.pause();
        else session->ses.resume();
        return NX_OK;
    });
}

void nx_free(void *ptr) { std::free(ptr); }

}  // extern "C"
