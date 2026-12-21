#include "HttpServer.h"

#include <boost/beast/core.hpp>
#include <boost/beast/http.hpp>

#include <chrono>
#include <iostream>
#include <memory>

namespace beast = boost::beast;
namespace http = beast::http;
using tcp = boost::asio::ip::tcp;

namespace {

class Session : public std::enable_shared_from_this<Session> {
public:
    Session(tcp::socket socket, HttpServer::ReadinessFn& readiness)
        : stream_(std::move(socket)), readiness_(readiness) {}

    void run() {
        // A client that connects and never sends must not hold the probe forever.
        stream_.expires_after(std::chrono::seconds(5));
        http::async_read(stream_, buffer_, request_,
                         [self = shared_from_this()](beast::error_code ec, std::size_t) {
                             if (!ec) self->respond();
                         });
    }

private:
    void respond() {
        auto res = std::make_shared<http::response<http::string_body>>();
        res->version(request_.version());
        res->set(http::field::server, "studyroom");
        res->keep_alive(false);

        const auto target = request_.target();
        if (request_.method() != http::verb::get && request_.method() != http::verb::head) {
            res->result(http::status::method_not_allowed);
            res->set(http::field::content_type, "text/plain");
            res->body() = "method not allowed\n";
        } else if (target == "/health") {
            // Liveness: the process is up and serving. Says nothing about the database, on purpose.
            res->result(http::status::ok);
            res->set(http::field::content_type, "text/plain");
            res->body() = "ok\n";
        } else if (target == "/ready") {
            Readiness r = readiness_();
            res->result(r.ready ? http::status::ok : http::status::service_unavailable);
            res->set(http::field::content_type, "application/json");
            res->body() = r.json + "\n";
        } else {
            res->result(http::status::not_found);
            res->set(http::field::content_type, "text/plain");
            res->body() = "not found\n";
        }
        res->prepare_payload();
        if (request_.method() == http::verb::head) res->body().clear();

        http::async_write(stream_, *res,
                          [self = shared_from_this(), res](beast::error_code, std::size_t) {
                              beast::error_code ignored;
                              self->stream_.socket().shutdown(tcp::socket::shutdown_send, ignored);
                          });
    }

    beast::tcp_stream stream_;
    beast::flat_buffer buffer_;
    http::request<http::empty_body> request_;
    HttpServer::ReadinessFn& readiness_;
};

}  // namespace

HttpServer::HttpServer(uint16_t port, ReadinessFn readiness)
    : acceptor_(io_), port_(port), readiness_(std::move(readiness)) {}

HttpServer::~HttpServer() {
    io_.stop();
    if (thread_.joinable()) thread_.join();
}

void HttpServer::start() {
    tcp::endpoint endpoint(tcp::v4(), port_);
    acceptor_.open(endpoint.protocol());
    acceptor_.set_option(boost::asio::socket_base::reuse_address(true));
    acceptor_.bind(endpoint);  // throws if the port is taken: a fatal startup error
    acceptor_.listen();
    std::cout << "HTTP listening on port: " << port_ << " (GET /health, GET /ready)\n";
    accept();
    thread_ = std::thread([this] { io_.run(); });
}

void HttpServer::accept() {
    acceptor_.async_accept([this](beast::error_code ec, tcp::socket socket) {
        if (ec == boost::asio::error::operation_aborted) return;  // shutting down
        if (!ec) std::make_shared<Session>(std::move(socket), readiness_)->run();
        accept();
    });
}
