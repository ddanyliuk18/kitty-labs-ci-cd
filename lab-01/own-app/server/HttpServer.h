#pragma once
// GET /health and GET /ready over HTTP/1.1 with Boost.Beast. Added for the Lab 1 bonus.
//
// It runs on its own io_context and thread, so a liveness probe is answered even while the
// TCP protocol thread is busy decoding an upload or waiting on the database.
#include <boost/asio.hpp>

#include <functional>
#include <string>
#include <thread>

struct Readiness {
    bool ready = false;
    std::string json;  // body for /ready
};

class HttpServer {
public:
    using ReadinessFn = std::function<Readiness()>;

    HttpServer(uint16_t port, ReadinessFn readiness);
    ~HttpServer();

    void start();  // binds the port (throws if it cannot) and starts the thread
    boost::asio::io_context& io_context() { return io_; }

private:
    void accept();

    boost::asio::io_context io_;
    boost::asio::ip::tcp::acceptor acceptor_;
    uint16_t port_;
    ReadinessFn readiness_;
    std::thread thread_;
};
