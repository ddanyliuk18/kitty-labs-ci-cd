cmake_minimum_required(VERSION 3.20)

if(DEFINED ENV{VCPKG_ROOT} AND NOT DEFINED CMAKE_TOOLCHAIN_FILE)
    set(CMAKE_TOOLCHAIN_FILE
        "$ENV{VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake"
        CACHE STRING "")
endif()

project(course_project_II LANGUAGES C CXX)

if(NOT DEFINED CMAKE_POLICY_VERSION_MINIMUM)
    set(CMAKE_POLICY_VERSION_MINIMUM "3.5" CACHE STRING "Minimum CMake policy version to use for third-party projects" FORCE)
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(BUILD_TESTING "Build tests" OFF)
option(USE_FETCHCONTENT_DEPS "Download dependencies with FetchContent when system packages are unavailable" ON)
# Lab 1: the server image needs neither the desktop client nor its audio/UI libraries.
# This copy of the project does not include client/ (see README); the original repo does.
option(BUILD_CLIENT "Build the desktop client (PortAudio, FTXUI)" OFF)
if(BUILD_CLIENT AND NOT EXISTS "${CMAKE_SOURCE_DIR}/client/CMakeLists.txt")
    message(FATAL_ERROR "BUILD_CLIENT=ON but client/ is not part of this copy. Build the client from the original repository.")
endif()

find_package(Threads REQUIRED)

set(Boost_NO_BOOST_CMAKE ON)
find_package(Boost QUIET)
find_package(boost_throw_exception QUIET CONFIG)
find_package(boost_exception QUIET CONFIG)

if(NOT Boost_FOUND)
    find_path(Boost_INCLUDE_DIR
        NAMES boost/version.hpp
        HINTS
            "$ENV{BOOST_ROOT}"
            "$ENV{Boost_INCLUDE_DIR}"
            "$ENV{BOOST_INCLUDEDIR}"
            "$ENV{VCPKG_ROOT}/installed/x64-windows"
            "$ENV{VCPKG_ROOT}/installed/x64-windows/include"
            "D:/vcpkg/installed/x64-windows"
            "D:/vcpkg/installed/x64-windows/include"
            "C:/vcpkg/installed/x64-windows"
            "C:/vcpkg/installed/x64-windows/include"
        PATH_SUFFIXES include
    )

    if(Boost_INCLUDE_DIR)
        set(Boost_INCLUDE_DIRS "${Boost_INCLUDE_DIR}")
        set(Boost_FOUND TRUE)
        set(Boost_VERSION "1.91.0")
        if(NOT TARGET Boost::headers)
            add_library(Boost::headers INTERFACE IMPORTED)
            set_target_properties(Boost::headers PROPERTIES
                INTERFACE_INCLUDE_DIRECTORIES "${Boost_INCLUDE_DIRS}")
        endif()
        message(STATUS "Using manually located Boost headers: ${Boost_INCLUDE_DIRS}")
    else()
        message(FATAL_ERROR "Boost headers were not found. Install Boost or point BOOST_ROOT/Boost_INCLUDE_DIR/VCPKG_ROOT to a valid installation.")
    endif()
endif()

if(Boost_FOUND)
    message(STATUS "Boost found: ${Boost_VERSION}")
endif()

if(MSVC)
    add_compile_options(/EHsc)
    add_compile_definitions(BOOST_NO_EXCEPTIONS=0)
endif()

include(FetchContent)

function(fetch_or_find_dependency dependency_name package_name repo_url tag)
    if(TARGET ${dependency_name} OR TARGET ${package_name}::${package_name} OR TARGET ${package_name})
        return()
    endif()

    set(_dependency_found FALSE)
    find_package(${package_name} QUIET CONFIG)
    if(TARGET ${dependency_name} OR TARGET ${package_name}::${package_name} OR TARGET ${package_name})
        message(STATUS "Using CMake package for ${dependency_name}")
        set(_dependency_found TRUE)
    endif()

    if(NOT _dependency_found)
        find_package(PkgConfig QUIET)
        if(PkgConfig_FOUND)
            if(${package_name} STREQUAL "Opus")
                pkg_check_modules(OPUS QUIET IMPORTED_TARGET opus)
                if(TARGET PkgConfig::OPUS)
                    message(STATUS "Using pkg-config package for ${dependency_name}")
                    set(_dependency_found TRUE)
                endif()
            elseif(${package_name} STREQUAL "portaudio")
                pkg_check_modules(PORTAUDIO QUIET IMPORTED_TARGET portaudio-2.0)
                if(TARGET PkgConfig::PORTAUDIO)
                    message(STATUS "Using pkg-config package for ${dependency_name}")
                    set(_dependency_found TRUE)
                endif()
            endif()
        endif()
    endif()

    if(_dependency_found)
        return()
    endif()

    if(NOT USE_FETCHCONTENT_DEPS)
        message(FATAL_ERROR "Could not find ${package_name} and FetchContent dependency download is disabled")
    endif()

    message(STATUS "Falling back to FetchContent for ${dependency_name}")
    FetchContent_Declare(${dependency_name}
        GIT_REPOSITORY ${repo_url}
        GIT_TAG        ${tag}
    )

    if(${dependency_name} STREQUAL "opus")
        set(OPUS_BUILD_TESTING OFF CACHE BOOL "" FORCE)
        set(OPUS_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
        set(OPUS_INSTALL_PKG_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
        set(OPUS_INSTALL_CMAKE_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
    elseif(${dependency_name} STREQUAL "portaudio")
        set(PA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
        set(PA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
        set(PA_USE_ASIO OFF CACHE BOOL "" FORCE)
    endif()

    FetchContent_MakeAvailable(${dependency_name})
endfunction()

# Opus — audio codec, used by server (encoder) and client (decoder)
fetch_or_find_dependency(opus Opus https://github.com/xiph/opus.git v1.5.2)

set(OPUS_TARGET opus)
if(TARGET PkgConfig::OPUS)
    set(OPUS_TARGET PkgConfig::OPUS)
endif()

if(BUILD_CLIENT)
# PortAudio — audio playback, used by client
fetch_or_find_dependency(portaudio portaudio https://github.com/PortAudio/portaudio.git v19.7.0)

set(PORTAUDIO_TARGET portaudio)
if(TARGET PkgConfig::PORTAUDIO)
    set(PORTAUDIO_TARGET PkgConfig::PORTAUDIO)
endif()
endif()

# FTXUI — terminal UI, used by client
if(BUILD_CLIENT AND NOT TARGET ftxui::component)
    set(FTXUI_BUILD_DOCS OFF CACHE BOOL "" FORCE)
    set(FTXUI_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(FTXUI_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    FetchContent_Declare(ftxui
            GIT_REPOSITORY https://github.com/ArthurSonzogni/FTXUI
            GIT_TAG        v5.0.0
    )
    FetchContent_MakeAvailable(ftxui)
endif()

# --- Targets ---

add_subdirectory(server)
if(BUILD_CLIENT)
    add_subdirectory(client)
endif()

# -- For Clients ---

option(BUILD_SERVER "Build server" OFF)
if(BUILD_SERVER)
    add_subdirectory(server)
endif()

# --- Tests ---

if(BUILD_TESTING)
    # Lab 1: prefer an installed GoogleTest (the image's test stage), download otherwise.
    find_package(GTest QUIET)
    if(NOT TARGET GTest::gtest)
        FetchContent_Declare(googletest
            GIT_REPOSITORY https://github.com/google/googletest.git
            GIT_TAG        v1.14.0
        )
        set(gtest_force_shared_crt ON CACHE BOOL "" FORCE)
        set(BUILD_GMOCK OFF CACHE BOOL "" FORCE)
        set(INSTALL_GTEST OFF CACHE BOOL "" FORCE)
        FetchContent_MakeAvailable(googletest)
    endif()
    enable_testing()
    add_subdirectory(tests)
endif()