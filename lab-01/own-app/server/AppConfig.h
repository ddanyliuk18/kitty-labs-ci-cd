#pragma once
// Runtime configuration, read once from the environment at startup (Lab 1: "read its
// configuration from the environment"). Added for the Lab 1 bonus; not in the original code.
#include <cstdint>
#include <filesystem>
#include <stdexcept>
#include <string>

#include "Protocol.h"

struct AppConfig {
    uint16_t http_port = 8080;
    uint16_t tcp_port = static_cast<uint16_t>(TCP_SERVER_PORT);
    uint16_t udp_port = static_cast<uint16_t>(UDP_SERVER_PORT);
    // A default-constructed config keeps the original behaviour (uploads/ relative to the
    // working directory), so the existing unit tests run unchanged. from_env() always
    // produces absolute paths.
    std::filesystem::path data_dir = ".";
    std::filesystem::path default_tracks_dir = "uploads/default";
    std::string database_url;  // empty = no persistence (original in-memory behaviour)
    int db_retries = 30;

    std::filesystem::path uploads_dir() const { return data_dir / "uploads"; }

    // Throws ConfigError with a message naming the variable.
    static AppConfig from_env();
    // One line per setting, with the password in DATABASE_URL masked.
    std::string describe() const;
};

struct ConfigError : std::runtime_error {
    using std::runtime_error::runtime_error;
};

// Process-wide, set once in main() before any thread starts, read-only afterwards.
const AppConfig& app_config();
void set_app_config(AppConfig config);
