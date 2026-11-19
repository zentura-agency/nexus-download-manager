// Torrent creation (create_torrent + set_piece_hashes).
#include "nx_internal.hpp"

#include <libtorrent/bencode.hpp>
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/error_code.hpp>

#include <ctime>
#include <iterator>

namespace {

std::string strip_trailing_slashes(std::string p) {
    while (p.size() > 1 && p.back() == '/') p.pop_back();
    return p;
}

std::string parent_of(const std::string &p) {
    auto pos = p.find_last_of('/');
    if (pos == std::string::npos) return ".";
    if (pos == 0) return "/";
    return p.substr(0, pos);
}

std::string leaf_of(const std::string &p) {
    auto pos = p.find_last_of('/');
    return pos == std::string::npos ? p : p.substr(pos + 1);
}

}  // namespace

extern "C" {

int nx_create_torrent(const nx_create_params *params, uint8_t **out_data, size_t *out_len, char *err,
                      size_t err_len) {
    if (params == nullptr || params->source_path == nullptr || out_data == nullptr || out_len == nullptr) {
        nx::set_error(err, err_len, "missing parameters");
        return NX_ERR_INVALID_ARGUMENT;
    }
    *out_data = nullptr;
    *out_len = 0;
    return nx::guarded(err, err_len, [&]() -> int {
        const std::string source = strip_trailing_slashes(params->source_path);
        if (source.empty()) {
            nx::set_error(err, err_len, "empty source path");
            return NX_ERR_INVALID_ARGUMENT;
        }
        lt::create_flags_t flags{};
        if (params->mode == NX_CREATE_V1_ONLY) flags |= lt::create_torrent::v1_only;
        else if (params->mode == NX_CREATE_V2_ONLY) flags |= lt::create_torrent::v2_only;

        lt::file_storage fs;
        // Skip hidden files (e.g. .DS_Store) except the root itself.
        lt::add_files(fs, source, [](const std::string &path) { return leaf_of(path).rfind('.', 0) != 0; }, flags);
        if (fs.num_files() == 0) {
            nx::set_error(err, err_len, "no files found at source path");
            return NX_ERR_IO;
        }
        lt::create_torrent ct(fs, params->piece_size > 0 ? params->piece_size : 0, flags);
        for (size_t i = 0; i < params->tracker_count; ++i) {
            const char *url = params->tracker_urls != nullptr ? params->tracker_urls[i] : nullptr;
            if (url == nullptr || *url == '\0') continue;
            int tier = params->tracker_tiers != nullptr ? params->tracker_tiers[i] : 0;
            ct.add_tracker(url, tier < 0 ? 0 : tier);
        }
        for (size_t i = 0; i < params->web_seed_count; ++i) {
            const char *url = params->web_seeds != nullptr ? params->web_seeds[i] : nullptr;
            if (url != nullptr && *url != '\0') ct.add_url_seed(url);
        }
        ct.set_priv(params->is_private != 0);
        if (params->comment != nullptr && *params->comment != '\0') ct.set_comment(params->comment);
        ct.set_creator(params->creator != nullptr && *params->creator != '\0' ? params->creator : "Nexus/1.0");
        ct.set_creation_date(params->creation_date > 0 ? static_cast<std::time_t>(params->creation_date)
                                                       : std::time(nullptr));

        lt::error_code ec;
        lt::set_piece_hashes(ct, parent_of(source), ec);
        if (ec) {
            nx::set_error(err, err_len, ec.message());
            return NX_ERR_IO;
        }
        std::vector<char> buf;
        lt::bencode(std::back_inserter(buf), ct.generate());
        *out_data = nx::dup_bytes(buf.data(), buf.size());
        if (*out_data == nullptr) return NX_ERR_INTERNAL;
        *out_len = buf.size();
        return NX_OK;
    });
}

}  // extern "C"
