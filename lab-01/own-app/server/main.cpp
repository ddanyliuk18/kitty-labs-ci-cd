#include "Server.h"
#include <filesystem>
#include <fstream>
#include <iostream>

namespace fs = std::filesystem;

namespace {

// Lab 1: fail at startup, with the path and the reason, rather than on the first upload.
bool prepare_data_dir(const AppConfig& config) {
    std::error_code ec;
    fs::create_directories(config.uploads_dir(), ec);
    if (ec) {
        std::cerr << "fatal: cannot create " << config.uploads_dir() << ": " << ec.message() << "\n";
        return false;
    }
    const fs::path probe = config.data_dir / ".write-test";
    std::ofstream out(probe);
    if (!out) {
        std::cerr << "fatal: DATA_DIR " << config.data_dir << " is not writable by this user\n";
        return false;
    }
    out.close();
    fs::remove(probe, ec);
    return true;
}

}  // namespace

int main() {
    // Lab 1: stdout is a pipe under Docker, so it is block-buffered and `docker logs` shows
    // nothing until the buffer fills. unitbuf flushes after every write.
    std::cout << std::unitbuf;

    AppConfig config;
    try {
        config = AppConfig::from_env();
    } catch (const ConfigError& e) {
        std::cerr << "fatal: invalid configuration: " << e.what() << "\n";
        return 2;
    }
    set_app_config(config);
    std::cout << "config: " << app_config().describe() << "\n";

    if (!prepare_data_dir(app_config())) {
        return 1;
    }

    try {
        Server server(app_config());
        return server.run();
    }
    catch (std::exception& e) {
        // The original returned 0 here, so a crash looked like a clean exit to Docker.
        std::cerr << "fatal: " << e.what() << "\n";
        return 1;
    }
}
