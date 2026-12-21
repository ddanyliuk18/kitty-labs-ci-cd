#pragma once
// Durable metadata for uploaded tracks, in PostgreSQL via libpq. Added for Lab 1 section 3.
//
// The audio bytes live on the DATA_DIR volume; this table only says which files are part
// of the library and under which id. Ephemeral state (rooms, users, UDP endpoints, voice)
// stays in memory on purpose: it is meaningless after the process that owned it is gone.
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

struct StoredTrack {
    uint16_t id = 0;
    std::string stored_path;  // relative to DATA_DIR
    std::string title;
};

class TrackStore {
public:
    explicit TrackStore(std::string database_url);

    // Retries once a second until the database answers, then creates the schema.
    // Returns false if it never answered within `retries` attempts.
    bool wait_until_ready(int retries);

    // Every stored track, ordered by id. Throws std::runtime_error on a database error.
    std::vector<StoredTrack> load_all() const;

    // Inserts one row and returns the id the database assigned, or nullopt on any error
    // (the reason is logged). The id doubles as the protocol's 16-bit track id.
    std::optional<uint16_t> insert(const std::string& stored_path, const std::string& title,
                                   uint16_t room_id, uint64_t size_bytes) const;

    // Best effort: used when the file could not be registered after its row was written.
    void remove(uint16_t id) const;

    // Opens a connection and runs SELECT 1. Fills `error` when it fails.
    bool ping(std::string& error) const;

private:
    std::string url_;
};
