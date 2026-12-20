#pragma once
#include <boost/asio.hpp>
#include <atomic>
#include <memory>
#include <thread>
#include "AppConfig.h"
#include "HttpServer.h"
#include "TrackStore.h"
#include "UserManager.h"
#include "RoomManager.h"
#include "TCPServer.h"
#include "UdpAudioServer.h"

class Server {
public:
    explicit Server(const AppConfig& config);
    // Blocks while serving. Returns non-zero if startup failed (Lab 1: exit code).
    int run();

private:
    bool restore_library();                                  // Lab 1
    uint16_t register_upload(const std::string& file_path);  // Lab 1
    Readiness readiness() const;                             // Lab 1

    const AppConfig& config_;
    boost::asio::io_context io_context;
    UserManager user_manager;
    RoomManager room_manager;
    TCPServer tcp_server;
    UdpAudioServer udp_server;
    std::unique_ptr<TrackStore> store_;  // null when DATABASE_URL is unset
    HttpServer http_server_;
    boost::asio::signal_set signals_;
    std::atomic<bool> ready_{false};
};
