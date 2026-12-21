#include "Server.h"
#include <csignal>
#include <cstdlib>
#include <filesystem>
#include <iostream>
#include <set>
#include <sstream>

namespace fs = std::filesystem;

namespace {

std::string json_escape(const std::string& s) {
    std::string out;
    for (char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': break;
            default: out += c;
        }
    }
    return out;
}

// uploads/room_12/<file>  ->  12 ; the layout is ours (see Executor::handle_upload_begin)
uint16_t room_from_path(const fs::path& file) {
    const std::string dir = file.parent_path().filename().string();
    if (dir.rfind("room_", 0) != 0) return 0;
    try {
        return static_cast<uint16_t>(std::stoi(dir.substr(5)));
    } catch (const std::exception&) {
        return 0;
    }
}

}  // namespace

Server::Server(const AppConfig& config)
    : config_(config)
    , room_manager(user_manager)
    , tcp_server(io_context, room_manager, user_manager)
    // Lab 1: the port and the default-track directory come from the environment.
    // The original resolved the directory from __FILE__, a path on the build machine.
    , udp_server(config.udp_port, room_manager, config.default_tracks_dir)
    , store_(config.database_url.empty() ? nullptr
                                         : std::make_unique<TrackStore>(config.database_url))
    , http_server_(config.http_port, [this] { return readiness(); })
    , signals_(http_server_.io_context(), SIGINT, SIGTERM)
{
    room_manager.set_on_first_user_joined([this](uint16_t room_id) {
        udp_server.startStreaming(room_id);
    });

    // Lab 1: was `udp_server.addTrack(track_path)`. Now decode, persist, then register.
    room_manager.set_on_track_added([this](const std::string& track_path) {
        return register_upload(track_path);
    });

    room_manager.set_list_tracks_fn([this]() -> std::vector<TrackListEntry> {
       return  udp_server.getTrackList();
    });

    room_manager.set_track_exists_fn([this](uint16_t track_id) -> bool {
        return  udp_server.isTrackExists(track_id);
    });

    room_manager.set_on_voice_start([this](uint32_t client_id, uint16_t room_id) {
        udp_server.onVoiceStart(client_id, room_id);
    });

    room_manager.set_on_voice_stop([this](uint32_t client_id, uint16_t room_id) {
        udp_server.onVoiceStop(client_id, room_id);
    });
}

int Server::run() {
    // Lab 1: liveness first, so /health answers while tracks decode and the database wakes up.
    http_server_.start();

    // Lab 1: PID 1 in a container gets SIGTERM from `docker stop`. Without a handler the
    // kernel ignores it for PID 1, and Docker falls back to SIGKILL after 10 seconds.
    signals_.async_wait([](const boost::system::error_code& ec, int signo) {
        if (ec) return;
        std::cout << "received signal " << signo << ", exiting" << std::endl;
        // A fast exit, NOT a graceful shutdown: nothing is drained and clients are not told.
        // Chosen because the UDP receive loop blocks in a syscall and cannot be joined.
        // Stored data stays consistent: database writes are single statements, and a
        // half-written upload is a file with no row, which the next start reports as an
        // orphan and ignores (it is not deleted). See REPORT.md, S2.3.
        std::_Exit(0);
    });

    udp_server.loadDefaultTracks();
    if (!restore_library()) {
        return 1;
    }
    ready_ = true;
    std::cout << "Server running... ready (tracks loaded: " << udp_server.trackCount() << ")\n";

    std::thread tcp_thread([this] {
        io_context.run();
        });

    std::thread udp_thread([this] {
        udp_server.run();
        });

    tcp_thread.join();
    udp_thread.join();
    return 0;
}

bool Server::restore_library() {
    if (!store_) {
        std::cout << "library: in memory only (DATABASE_URL unset) - uploads are lost on restart\n";
        return true;
    }
    if (!store_->wait_until_ready(config_.db_retries)) {
        std::cerr << "fatal: database unreachable after " << config_.db_retries
                  << " attempt(s) - giving up\n";
        return false;
    }

    std::vector<StoredTrack> rows;
    try {
        rows = store_->load_all();
    } catch (const std::exception& e) {
        std::cerr << "fatal: cannot read the track library: " << e.what() << "\n";
        return false;
    }

    std::set<std::string> known;
    size_t restored = 0, missing = 0, broken = 0, orphans = 0;
    for (const auto& row : rows) {
        known.insert(row.stored_path);
        const fs::path file = config_.data_dir / row.stored_path;
        std::error_code ec;
        if (!fs::is_regular_file(file, ec)) {
            // Metadata without audio: the volume was replaced or the file deleted by hand.
            // Skip it rather than fail the whole start; the row is kept for an operator.
            std::cerr << "library: track " << row.id << " skipped - file missing: " << file << "\n";
            ++missing;
            continue;
        }
        auto track = udp_server.loadTrack(file.string());
        if (!track) {
            ++broken;
            continue;
        }
        track->name = row.title;
        if (udp_server.registerTrack(track, row.id, true) != 0) ++restored;
    }

    // Audio without metadata: an upload interrupted before its row was written.
    std::error_code ec;
    if (fs::is_directory(config_.uploads_dir(), ec)) {
        for (const auto& entry : fs::recursive_directory_iterator(config_.uploads_dir(), ec)) {
            if (!entry.is_regular_file()) continue;
            const std::string rel = entry.path().lexically_relative(config_.data_dir).generic_string();
            if (known.count(rel) == 0) {
                std::cerr << "library: orphan file ignored (no metadata): " << rel << "\n";
                ++orphans;
            }
        }
    }

    std::cout << "library restored: " << restored << " track(s) from postgres, " << missing
              << " missing file(s), " << broken << " undecodable, " << orphans
              << " orphan file(s)\n";
    return true;
}

uint16_t Server::register_upload(const std::string& file_path) {
    auto track = udp_server.loadTrack(file_path);
    if (!track) return 0;  // Executor answers UploadFailed and deletes the file

    if (!store_) {
        return udp_server.registerTrack(track, 0, false);  // original behaviour
    }

    std::error_code ec;
    const fs::path file(file_path);
    const auto size = fs::file_size(file, ec);
    const std::string rel = file.lexically_relative(config_.data_dir).generic_string();
    if (ec || rel.empty() || rel.rfind("..", 0) == 0) {
        std::cerr << "upload outside DATA_DIR refused: " << file_path << "\n";
        return 0;
    }

    // Row first, then memory. If the insert fails the upload fails and its file is removed
    // (UploadState's destructor), so a file never outlives a failed write.
    auto id = store_->insert(rel, track->name, room_from_path(file), size);
    if (!id) return 0;

    if (udp_server.registerTrack(track, *id, true) == 0) {
        store_->remove(*id);
        return 0;
    }
    std::cout << "track persisted: id=" << *id << " path=" << rel << "\n";
    return *id;
}

Readiness Server::readiness() const {
    if (!ready_) {
        return {false, R"({"ready":false,"reason":"starting"})"};
    }
    std::ostringstream body;
    const size_t tracks = udp_server.trackCount();
    if (!store_) {
        body << R"({"ready":true,"library":"memory","tracks":)" << tracks << "}";
        return {true, body.str()};
    }
    std::string error;
    if (!store_->ping(error)) {
        body << R"({"ready":false,"library":"postgres","tracks":)" << tracks
             << R"(,"db":")" << json_escape(error) << R"("})";
        return {false, body.str()};
    }
    body << R"({"ready":true,"library":"postgres","tracks":)" << tracks << R"(,"db":"ok"})";
    return {true, body.str()};
}
