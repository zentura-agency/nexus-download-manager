// Internal helpers shared by the bridge translation units. Not part of the public C API.
#pragma once

#include "nexus_lt.h"

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/info_hash.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/torrent_handle.hpp>
#include <libtorrent/torrent_info.hpp>

#include <cstdlib>
#include <cstring>
#include <exception>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace lt = libtorrent;

/// Concrete session object behind the opaque `nx_session` handle.
///
/// `ses` methods are thread-safe (libtorrent marshals them onto its network thread).
/// The two lookup maps are guarded by `mutex`.
struct nx_session {
    explicit nx_session(lt::session_params &&params) : ses(std::move(params)) {}

    lt::session ses;
    std::mutex mutex;
    std::unordered_map<std::string, lt::torrent_handle> torrents;  // canonical hash -> handle
    std::unordered_map<lt::torrent_handle, std::string> keys;      // handle -> canonical hash
    int dht_nodes_metric = -1;
    int peers_metric = -1;
};

namespace nx {

/// Writes `msg` into a caller-provided error buffer (always NUL-terminated).
inline void set_error(char *err, size_t err_len, const std::string &msg) {
    if (err == nullptr || err_len == 0) return;
    size_t n = msg.size() < err_len - 1 ? msg.size() : err_len - 1;
    std::memcpy(err, msg.data(), n);
    err[n] = '\0';
}

/// malloc'ed copy of a string (never returns NULL unless allocation fails).
inline char *dup_string(const std::string &s) {
    char *p = static_cast<char *>(std::malloc(s.size() + 1));
    if (p == nullptr) return nullptr;
    std::memcpy(p, s.data(), s.size());
    p[s.size()] = '\0';
    return p;
}

/// malloc'ed copy of a byte buffer.
inline uint8_t *dup_bytes(const char *data, size_t len) {
    if (len == 0) return nullptr;
    uint8_t *p = static_cast<uint8_t *>(std::malloc(len));
    if (p == nullptr) return nullptr;
    std::memcpy(p, data, len);
    return p;
}

inline std::string to_hex(const char *data, size_t len) {
    static const char digits[] = "0123456789abcdef";
    std::string out;
    out.reserve(len * 2);
    for (size_t i = 0; i < len; ++i) {
        auto b = static_cast<unsigned char>(data[i]);
        out.push_back(digits[b >> 4]);
        out.push_back(digits[b & 0x0f]);
    }
    return out;
}

inline std::string hex_v1(const lt::info_hash_t &ih) {
    return ih.has_v1() ? to_hex(ih.v1.data(), ih.v1.size()) : std::string();
}

inline std::string hex_v2(const lt::info_hash_t &ih) {
    return ih.has_v2() ? to_hex(ih.v2.data(), ih.v2.size()) : std::string();
}

/// Canonical key: v1 hex when present, otherwise v2 hex.
inline std::string canonical(const lt::info_hash_t &ih) {
    return ih.has_v1() ? hex_v1(ih) : hex_v2(ih);
}

inline void copy_hash(char *dst, const std::string &hex) {
    size_t n = hex.size() < NX_HASH_BUF - 1 ? hex.size() : NX_HASH_BUF - 1;
    std::memcpy(dst, hex.data(), n);
    dst[n] = '\0';
}

/// Finds the handle for a canonical hash. Returns false when unknown or invalid.
inline bool find_handle(nx_session *s, const char *ih, lt::torrent_handle &out) {
    if (s == nullptr || ih == nullptr) return false;
    std::lock_guard<std::mutex> lock(s->mutex);
    auto it = s->torrents.find(ih);
    if (it == s->torrents.end() || !it->second.is_valid()) return false;
    out = it->second;
    return true;
}

/// Canonical key for a handle (registered key first, then the handle's own hashes).
inline std::string key_for(nx_session *s, const lt::torrent_handle &h) {
    {
        std::lock_guard<std::mutex> lock(s->mutex);
        auto it = s->keys.find(h);
        if (it != s->keys.end()) return it->second;
    }
    if (!h.is_valid()) return std::string();
    return canonical(h.info_hashes());
}

/// Runs `body`, converting any exception into an error code + message.
template <typename F>
int guarded(char *err, size_t err_len, F &&body) {
    try {
        return body();
    } catch (const lt::system_error &e) {
        set_error(err, err_len, e.code().message());
        return NX_ERR_LIBTORRENT;
    } catch (const std::bad_alloc &) {
        set_error(err, err_len, "out of memory");
        return NX_ERR_INTERNAL;
    } catch (const std::exception &e) {
        set_error(err, err_len, e.what());
        return NX_ERR_INTERNAL;
    } catch (...) {
        set_error(err, err_len, "unknown error");
        return NX_ERR_INTERNAL;
    }
}

/// Fills an nx_metadata from torrent_info plus explicit tracker / web seed lists.
int fill_metadata(const lt::torrent_info &ti, const std::vector<lt::announce_entry> &trackers,
                  const std::vector<std::string> &web_seeds, nx_metadata *out);

}  // namespace nx
