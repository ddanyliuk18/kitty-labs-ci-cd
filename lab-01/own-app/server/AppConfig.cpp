#include "AppConfig.h"

#include <cstdlib>
#include <sstream>

namespace {

AppConfig g_config;

std::string env_or(const char* name, const std::string& fallback) {
    const char* value = std::getenv(name);
    return (value != nullptr && *value != '\0') ? std::string(value) : fallback;
}

long parse_int(const char* name, const std::string& text, long min, long max) {
    std::size_t used = 0;
    long value = 0;
    try {
        value = std::stol(text, &used);
    } catch (const std::exception&) {
        throw ConfigError(std::string(name) + "='" + text + "' is not a number");
    }
    if (used != text.size()) {
        throw ConfigError(std::string(name) + "='" + text + "' is not a whole number");
    }
    if (value < min || value > max) {
        throw ConfigError(std::string(name) + "=" + text + " is outside " +
                          std::to_string(min) + ".." + std::to_string(max));
    }
    return value;
}

uint16_t port_from_env(const char* name, uint16_t fallback) {
    return static_cast<uint16_t>(
        parse_int(name, env_or(name, std::to_string(fallback)), 1, 65535));
}

std::string mask_password(const std::string& url) {
    // postgresql://user:secret@host/db  ->  postgresql://user:***@host/db
    const auto scheme = url.find("://");
    const auto at = url.find('@');
    if (scheme == std::string::npos || at == std::string::npos || at < scheme) return url;
    const auto colon = url.find(':', scheme + 3);
    if (colon == std::string::npos || colon > at) return url;
    return url.substr(0, colon + 1) + "***" + url.substr(at);
}

}  // namespace

AppConfig AppConfig::from_env() {
    AppConfig c;
    c.http_port = port_from_env("HTTP_PORT", 8080);
    c.tcp_port = port_from_env("TCP_PORT", static_cast<uint16_t>(TCP_SERVER_PORT));
    c.udp_port = port_from_env("UDP_PORT", static_cast<uint16_t>(UDP_SERVER_PORT));
    if (c.http_port == c.tcp_port) {
        throw ConfigError("HTTP_PORT and TCP_PORT must differ (both " +
                          std::to_string(c.tcp_port) + ")");
    }

    // Absolute from here on: nothing depends on the directory the process was started in.
    c.data_dir = std::filesystem::absolute(env_or("DATA_DIR", "/data")).lexically_normal();
    c.default_tracks_dir =
        std::filesystem::absolute(env_or("DEFAULT_TRACKS_DIR", "/app/tracks")).lexically_normal();

    c.database_url = env_or("DATABASE_URL", "");
    if (!c.database_url.empty() && c.database_url.rfind("postgres", 0) != 0) {
        throw ConfigError("DATABASE_URL must start with postgresql:// (got '" +
                          mask_password(c.database_url) + "')");
    }
    c.db_retries = static_cast<int>(parse_int("DB_RETRIES", env_or("DB_RETRIES", "30"), 1, 600));
    return c;
}

std::string AppConfig::describe() const {
    std::ostringstream out;
    out << "HTTP_PORT=" << http_port << " TCP_PORT=" << tcp_port << " UDP_PORT=" << udp_port
        << " DATA_DIR=" << data_dir.string()
        << " DEFAULT_TRACKS_DIR=" << default_tracks_dir.string() << " DATABASE_URL="
        << (database_url.empty() ? std::string("(unset: in-memory library)")
                                 : mask_password(database_url))
        << " DB_RETRIES=" << db_retries;
    return out.str();
}

const AppConfig& app_config() { return g_config; }

void set_app_config(AppConfig config) { g_config = std::move(config); }
