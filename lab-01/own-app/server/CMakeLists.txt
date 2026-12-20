add_executable(server
    main.cpp
    TCPServer.cpp
    TCPConnection.cpp
    PacketParser.cpp
    PacketBuilder.cpp
    Executor.cpp
    RoomManager.cpp
    UserManager.cpp
    Server.cpp
    UdpAudioServer.cpp
    Mp3Decoder.cpp
    Resampler.cpp
        ../shared/AudioEncoder.cpp
        ../shared/MusicStreamer.cpp
    UdpSocket.cpp
    ../boost_throw_exception_compat.cpp
    # Lab 1
    AppConfig.cpp
    HttpServer.cpp
    TrackStore.cpp
)

# Lab 1: libpq (PostgreSQL's C client) for the persisted track library. pkg-config, the
# same way the top-level CMakeLists finds Opus.
find_package(PkgConfig REQUIRED)
pkg_check_modules(LIBPQ REQUIRED IMPORTED_TARGET libpq)

target_include_directories(server PRIVATE
    ${Boost_INCLUDE_DIRS}
    ${CMAKE_SOURCE_DIR}/shared
)

target_link_libraries(server PRIVATE
    Boost::headers
    ${OPUS_TARGET}
    PkgConfig::LIBPQ
    Threads::Threads
)

if(WIN32)
    target_link_libraries(server PRIVATE ws2_32 wsock32)
    target_compile_definitions(server PRIVATE _WIN32_WINNT=0x0601)
endif()