/*
 * nexus_lt.h — pure C API over libtorrent-rasterbar 2.0 used by NexusTorrent.
 *
 * Conventions
 *  - Every function returning `int` returns NX_OK (0) on success or a negative
 *    `nx_result` code. When an error buffer (`err`, `err_len`) is supplied, a
 *    NUL-terminated, human readable message is written into it on failure.
 *  - No C++ exception ever crosses this boundary.
 *  - Torrents are addressed by their canonical info-hash: lowercase hex of the
 *    v1 SHA-1 info-hash when present, otherwise of the v2 SHA-256 info-hash.
 *  - Memory returned through out-pointers is allocated by the bridge and must be
 *    released with the matching nx_*_free function (or nx_free for raw buffers).
 *  - All functions are thread-safe with respect to each other, except that
 *    nx_session_destroy must not run concurrently with any other call on the same
 *    session, and nx_session_wait_for_alert / nx_session_pop_alerts must be called
 *    from a single consumer thread.
 */
#ifndef NEXUS_LT_H
#define NEXUS_LT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------------- */
/* Result codes                                                              */
/* ------------------------------------------------------------------------- */

typedef enum nx_result {
    NX_OK = 0,
    NX_ERR_INVALID_ARGUMENT = -1,
    NX_ERR_NOT_FOUND = -2,
    NX_ERR_DUPLICATE = -3,
    NX_ERR_PARSE = -4,
    NX_ERR_LIBTORRENT = -5,
    NX_ERR_NO_METADATA = -6,
    NX_ERR_IO = -7,
    NX_ERR_INTERNAL = -8
} nx_result;

/** Length of a canonical info-hash buffer (64 hex chars + NUL). */
#define NX_HASH_BUF 65

/* ------------------------------------------------------------------------- */
/* Session                                                                   */
/* ------------------------------------------------------------------------- */

typedef struct nx_session nx_session;

typedef enum nx_encryption {
    NX_ENC_ENABLED = 0,  /* prefer encryption, accept plaintext */
    NX_ENC_FORCED = 1,   /* require RC4 encrypted connections */
    NX_ENC_DISABLED = 2  /* plaintext only */
} nx_encryption;

typedef enum nx_proxy_type {
    NX_PROXY_NONE = 0,
    NX_PROXY_HTTP = 1,
    NX_PROXY_SOCKS5 = 2
} nx_proxy_type;

/** Session configuration. Strings may be NULL (meaning "default"/"none"). */
typedef struct nx_session_config {
    const char *listen_interfaces;   /* e.g. "0.0.0.0:6881,[::]:6881" or "127.0.0.1:0" */
    int enable_dht;
    int enable_lsd;
    int enable_upnp;
    int enable_natpmp;
    int enable_pex;                  /* only honored at session creation (ut_pex plugin) */
    int dht_bootstrap;               /* use the public DHT bootstrap nodes */
    int encryption;                  /* nx_encryption */
    int download_rate_limit;         /* bytes/s, 0 = unlimited */
    int upload_rate_limit;           /* bytes/s, 0 = unlimited */
    int connections_limit;
    int active_downloads;
    int active_seeds;
    int active_limit;
    int anonymous_mode;
    int allow_multiple_connections_per_ip;
    int ignore_limits_on_local_network; /* 0 = global limits also apply to LAN/loopback peers */
    int enable_utp;
    int enable_tcp;
    int min_reconnect_time;          /* seconds before re-dialing a known peer; 0 = default (60) */
    int proxy_type;                  /* nx_proxy_type */
    const char *proxy_host;
    int proxy_port;
    const char *proxy_username;
    const char *proxy_password;
    /* Optional previously saved session state (nx_session_save_state). */
    const uint8_t *state;
    size_t state_len;
} nx_session_config;

/** Creates a session. On success *out_session receives the handle. */
int nx_session_create(const nx_session_config *config, nx_session **out_session,
                      char *err, size_t err_len);

/** Applies changed settings to a running session (PEX changes need a new session). */
int nx_session_apply_config(nx_session *session, const nx_session_config *config,
                            char *err, size_t err_len);

/** Destroys a session (blocks until libtorrent has shut down). NULL is ignored. */
void nx_session_destroy(nx_session *session);

/** Serializes session state (DHT routing table) into a malloc'ed buffer. */
int nx_session_save_state(nx_session *session, uint8_t **out_data, size_t *out_len,
                          char *err, size_t err_len);

/** Listening state: *out_port receives the first TCP listen port (0 if none). */
int nx_session_listen_info(nx_session *session, int *out_is_listening, int *out_port);

/** Requests a session statistics alert (NX_ALERT_SESSION_STATS). */
int nx_session_post_stats(nx_session *session);

/** Pauses / resumes the whole session. */
int nx_session_set_paused(nx_session *session, int paused);

/* ------------------------------------------------------------------------- */
/* Adding torrents                                                           */
/* ------------------------------------------------------------------------- */

enum {
    NX_ADD_PAUSED = 1 << 0,
    NX_ADD_AUTO_MANAGED = 1 << 1,
    NX_ADD_SEQUENTIAL = 1 << 2,
    NX_ADD_DONT_DOWNLOAD = 1 << 3 /* default_dont_download: files start at priority 0 */
};

typedef struct nx_add_params {
    const char *save_path;           /* required for magnet/bytes; optional override for resume */
    int flags;                       /* NX_ADD_* */
    const uint8_t *file_priorities;  /* optional, 0..7 per file index */
    size_t file_priorities_count;
    int download_limit;              /* bytes/s, 0 = unlimited */
    int upload_limit;                /* bytes/s, 0 = unlimited */
    int max_connections;             /* 0 = libtorrent default */
    int max_uploads;                 /* <0 or 0 = unlimited */
} nx_add_params;

typedef struct nx_add_result {
    char info_hash[NX_HASH_BUF];     /* canonical */
    char info_hash_v1[NX_HASH_BUF];  /* empty when absent */
    char info_hash_v2[NX_HASH_BUF];  /* empty when absent */
} nx_add_result;

int nx_add_magnet(nx_session *session, const char *uri, const nx_add_params *params,
                  nx_add_result *out, char *err, size_t err_len);
int nx_add_torrent_bytes(nx_session *session, const uint8_t *data, size_t len,
                         const nx_add_params *params, nx_add_result *out,
                         char *err, size_t err_len);
int nx_add_resume_data(nx_session *session, const uint8_t *data, size_t len,
                       const nx_add_params *params, nx_add_result *out,
                       char *err, size_t err_len);

/* ------------------------------------------------------------------------- */
/* Per-torrent control                                                       */
/* ------------------------------------------------------------------------- */

int nx_torrent_pause(nx_session *s, const char *ih);   /* clears auto_managed */
int nx_torrent_resume(nx_session *s, const char *ih);  /* sets auto_managed */
int nx_torrent_remove(nx_session *s, const char *ih, int delete_files);
int nx_torrent_force_recheck(nx_session *s, const char *ih);
/** Re-announces to trackers; also DHT announces unless the torrent is private. */
int nx_torrent_force_reannounce(nx_session *s, const char *ih);
int nx_torrent_set_file_priorities(nx_session *s, const char *ih, const uint8_t *priorities, size_t count);
int nx_torrent_set_sequential(nx_session *s, const char *ih, int enabled);
int nx_torrent_set_limits(nx_session *s, const char *ih, int download_limit, int upload_limit);
int nx_torrent_set_max_connections(nx_session *s, const char *ih, int max_connections);
int nx_torrent_set_max_uploads(nx_session *s, const char *ih, int max_uploads);

typedef enum nx_queue_move {
    NX_QUEUE_UP = 0,
    NX_QUEUE_DOWN = 1,
    NX_QUEUE_TOP = 2,
    NX_QUEUE_BOTTOM = 3
} nx_queue_move;

int nx_torrent_queue_move(nx_session *s, const char *ih, int move);
int nx_torrent_add_tracker(nx_session *s, const char *ih, const char *url, int tier,
                           char *err, size_t err_len);
/** Forgets every known (unconnected) peer entry so libtorrent re-evaluates connect candidates. */
int nx_torrent_clear_peers(nx_session *s, const char *ih);
int nx_torrent_connect_peer(nx_session *s, const char *ih, const char *ip, int port,
                            char *err, size_t err_len);
/** Asynchronous; produces NX_ALERT_SAVE_RESUME_DATA or NX_ALERT_SAVE_RESUME_DATA_FAILED. */
int nx_torrent_save_resume_data(nx_session *s, const char *ih);
/** Exports a .torrent file (bencoded) when metadata is known. */
int nx_torrent_export_torrent(nx_session *s, const char *ih, uint8_t **out_data, size_t *out_len,
                              char *err, size_t err_len);

/* ------------------------------------------------------------------------- */
/* Queries                                                                   */
/* ------------------------------------------------------------------------- */

typedef enum nx_torrent_state {
    NX_STATE_CHECKING_FILES = 1,
    NX_STATE_DOWNLOADING_METADATA = 2,
    NX_STATE_DOWNLOADING = 3,
    NX_STATE_FINISHED = 4,
    NX_STATE_SEEDING = 5,
    NX_STATE_CHECKING_RESUME_DATA = 7
} nx_torrent_state;

typedef struct nx_torrent_status {
    char info_hash[NX_HASH_BUF];
    int state;                 /* nx_torrent_state */
    int is_paused;
    int is_auto_managed;
    int is_sequential;
    int has_metadata;
    int is_seeding;
    int is_finished;
    int need_save_resume;
    int is_private;
    int has_error;
    double progress;           /* 0…1 of wanted data */
    int64_t download_rate;     /* payload bytes/s */
    int64_t upload_rate;
    int num_peers;             /* connected peers (incl. seeds) */
    int num_seeds;             /* connected seeds */
    int list_peers;
    int list_seeds;
    int num_complete;          /* scrape; -1 unknown */
    int num_incomplete;        /* scrape; -1 unknown */
    int64_t total_wanted;
    int64_t total_wanted_done;
    int64_t total_done;
    int64_t total_size;
    int64_t all_time_download;
    int64_t all_time_upload;
    int64_t total_payload_download;
    int64_t total_payload_upload;
    int64_t active_duration;   /* seconds */
    int64_t finished_duration;
    int64_t seeding_duration;
    double distributed_copies; /* -1 when unknown */
    int queue_position;        /* -1 when not queued */
    int piece_length;
    int num_pieces;
    int download_limit;
    int upload_limit;
    int max_connections;
    int max_uploads;
    int64_t added_time;        /* unix seconds */
    int64_t completed_time;    /* unix seconds, 0 = not completed */
    char *name;                /* malloc'ed */
    char *save_path;           /* malloc'ed */
    char *error;               /* malloc'ed, empty when none */
} nx_torrent_status;

int nx_torrent_get_status(nx_session *s, const char *ih, nx_torrent_status *out);
void nx_torrent_status_free_fields(nx_torrent_status *status);
/** Statuses of every torrent in the session (one synchronous round-trip). */
int nx_session_get_all_status(nx_session *s, nx_torrent_status **out, size_t *out_count);
void nx_torrent_status_array_free(nx_torrent_status *statuses, size_t count);

typedef struct nx_file_info {
    char *path;                /* relative path incl. torrent root directory, '/' separated */
    int64_t size;
    int64_t offset;
    int priority;              /* 0…7 */
    int64_t downloaded;        /* verified + written bytes */
    int is_pad;
    int is_symlink;
} nx_file_info;

int nx_torrent_get_files(nx_session *s, const char *ih, nx_file_info **out, size_t *out_count);
void nx_file_info_array_free(nx_file_info *files, size_t count);

enum {
    NX_PEER_SOURCE_TRACKER = 1 << 0,
    NX_PEER_SOURCE_DHT = 1 << 1,
    NX_PEER_SOURCE_PEX = 1 << 2,
    NX_PEER_SOURCE_LSD = 1 << 3,
    NX_PEER_SOURCE_RESUME = 1 << 4,
    NX_PEER_SOURCE_INCOMING = 1 << 5
};

typedef enum nx_connection_type {
    NX_CONN_TCP = 0,
    NX_CONN_UTP = 1,
    NX_CONN_WEB_SEED = 2,
    NX_CONN_HTTP_SEED = 3
} nx_connection_type;

typedef struct nx_peer_info {
    char *ip;
    int port;
    char *client;
    char *flags;               /* qBittorrent-style flag letters, e.g. "D U I E" */
    int source;                /* NX_PEER_SOURCE_* bitmask */
    int connection_type;       /* nx_connection_type */
    int is_encrypted;
    int is_incoming;
    int is_seed;
    double progress;
    int64_t download_rate;
    int64_t upload_rate;
    int64_t total_download;
    int64_t total_upload;
} nx_peer_info;

int nx_torrent_get_peers(nx_session *s, const char *ih, nx_peer_info **out, size_t *out_count);
void nx_peer_info_array_free(nx_peer_info *peers, size_t count);

typedef enum nx_tracker_status {
    NX_TRACKER_NOT_CONTACTED = 0,
    NX_TRACKER_UPDATING = 1,
    NX_TRACKER_WORKING = 2,
    NX_TRACKER_ERROR = 3,
    NX_TRACKER_DISABLED = 4
} nx_tracker_status;

typedef struct nx_tracker_info {
    char *url;
    int tier;
    int status;                /* nx_tracker_status */
    char *message;             /* empty when none */
    int scrape_complete;       /* -1 unknown */
    int scrape_incomplete;
    int scrape_downloaded;
    int64_t next_announce;     /* unix seconds, 0 unknown */
    int fails;
} nx_tracker_info;

int nx_torrent_get_trackers(nx_session *s, const char *ih, nx_tracker_info **out, size_t *out_count);
void nx_tracker_info_array_free(nx_tracker_info *trackers, size_t count);

typedef struct nx_piece_info {
    int piece_count;
    uint8_t *have;             /* ceil(piece_count/8) bytes, MSB first */
    size_t have_len;
    int *downloading;
    size_t downloading_count;
    int *availability;         /* piece_count entries, NULL when unknown */
    size_t availability_count;
} nx_piece_info;

int nx_torrent_get_pieces(nx_session *s, const char *ih, nx_piece_info *out);
void nx_piece_info_free_fields(nx_piece_info *info);

typedef enum nx_protocol {
    NX_PROTOCOL_V1 = 1,
    NX_PROTOCOL_V2 = 2,
    NX_PROTOCOL_HYBRID = 3
} nx_protocol;

typedef struct nx_metadata {
    char *name;
    char info_hash_v1[NX_HASH_BUF];
    char info_hash_v2[NX_HASH_BUF];
    int protocol_version;      /* nx_protocol */
    int64_t total_size;
    int piece_length;
    int piece_count;
    int is_private;
    char *comment;
    char *creator;
    int64_t creation_date;     /* unix seconds, 0 unknown */
    nx_file_info *files;       /* priority = 4, downloaded = 0 */
    size_t file_count;
    char **tracker_urls;
    int *tracker_tiers;
    size_t tracker_count;
    char **web_seeds;
    size_t web_seed_count;
} nx_metadata;

int nx_torrent_get_metadata(nx_session *s, const char *ih, nx_metadata *out,
                            char *err, size_t err_len);
/** Parses .torrent bytes with libtorrent (no session needed). */
int nx_parse_torrent_bytes(const uint8_t *data, size_t len, nx_metadata *out,
                           char *err, size_t err_len);
void nx_metadata_free_fields(nx_metadata *meta);

/* ------------------------------------------------------------------------- */
/* Alerts                                                                    */
/* ------------------------------------------------------------------------- */

typedef enum nx_alert_type {
    NX_ALERT_METADATA_RECEIVED = 1,
    NX_ALERT_TORRENT_FINISHED = 2,
    NX_ALERT_STATE_CHANGED = 3,          /* int_value = new state, int_value2 = previous */
    NX_ALERT_SAVE_RESUME_DATA = 4,       /* data = bencoded resume data */
    NX_ALERT_SAVE_RESUME_DATA_FAILED = 5,
    NX_ALERT_TORRENT_ERROR = 6,          /* str_value = file name */
    NX_ALERT_FILE_ERROR = 7,             /* str_value = file name */
    NX_ALERT_TRACKER_ERROR = 8,          /* str_value = tracker URL, int_value = times in row */
    NX_ALERT_TRACKER_WARNING = 9,        /* str_value = tracker URL */
    NX_ALERT_TRACKER_REPLY = 10,         /* str_value = tracker URL, int_value = peers */
    NX_ALERT_LISTEN_SUCCEEDED = 11,      /* str_value = address, int_value = port */
    NX_ALERT_LISTEN_FAILED = 12,         /* str_value = interface, int_value = port */
    NX_ALERT_TORRENT_REMOVED = 13,
    NX_ALERT_TORRENT_DELETED = 14,
    NX_ALERT_TORRENT_DELETE_FAILED = 15,
    NX_ALERT_ADD_TORRENT_FAILED = 16,
    NX_ALERT_HASH_FAILED = 17,           /* int_value = piece index */
    NX_ALERT_PERFORMANCE_WARNING = 18,   /* int_value = warning code */
    NX_ALERT_DHT_BOOTSTRAP = 19,
    NX_ALERT_TORRENT_PAUSED = 20,
    NX_ALERT_TORRENT_RESUMED = 21,
    NX_ALERT_TORRENT_CHECKED = 22,
    NX_ALERT_SESSION_STATS = 23,         /* int_value = DHT nodes, int_value2 = connected peers */
    NX_ALERT_TRACKER_ANNOUNCE = 24       /* str_value = tracker URL */
} nx_alert_type;

typedef struct nx_alert {
    int type;                  /* nx_alert_type */
    char info_hash[NX_HASH_BUF]; /* canonical; empty for session alerts */
    char *message;             /* malloc'ed, never NULL */
    char *str_value;           /* malloc'ed, may be NULL */
    int int_value;
    int int_value2;
    uint8_t *data;             /* malloc'ed, may be NULL */
    size_t data_len;
} nx_alert;

/** Blocks up to timeout_ms for an alert. Returns 1 when alerts are pending, 0 on timeout. */
int nx_session_wait_for_alert(nx_session *session, int timeout_ms);
/** Pops all pending alerts (copied into an array; release with nx_alert_array_free). */
int nx_session_pop_alerts(nx_session *session, nx_alert **out, size_t *out_count);
void nx_alert_array_free(nx_alert *alerts, size_t count);

/* ------------------------------------------------------------------------- */
/* Torrent creation                                                          */
/* ------------------------------------------------------------------------- */

typedef enum nx_create_mode {
    NX_CREATE_HYBRID = 0,
    NX_CREATE_V1_ONLY = 1,
    NX_CREATE_V2_ONLY = 2
} nx_create_mode;

typedef struct nx_create_params {
    const char *source_path;   /* file or directory */
    int piece_size;            /* 0 = automatic */
    int is_private;
    int mode;                  /* nx_create_mode */
    const char *const *tracker_urls;
    const int *tracker_tiers;  /* parallel to tracker_urls */
    size_t tracker_count;
    const char *const *web_seeds;
    size_t web_seed_count;
    const char *comment;       /* may be NULL */
    const char *creator;       /* may be NULL (defaults to "Nexus/1.0") */
    int64_t creation_date;     /* unix seconds, 0 = now */
} nx_create_params;

int nx_create_torrent(const nx_create_params *params, uint8_t **out_data, size_t *out_len,
                      char *err, size_t err_len);

/* ------------------------------------------------------------------------- */
/* Memory                                                                    */
/* ------------------------------------------------------------------------- */

void nx_free(void *ptr);

#ifdef __cplusplus
}
#endif

#endif /* NEXUS_LT_H */
