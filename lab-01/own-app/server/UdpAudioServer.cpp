#include "UdpAudioServer.h"
#include <algorithm>
#include <cstring>
#include <iostream>
#include <memory>
#include <stdexcept>

UdpAudioServer::UdpAudioServer(unsigned short udp_port,
                               RoomManager &room_manager,
                               std::filesystem::path resource_dir)
    : room_manager_(room_manager), udp_socket_(udp_port),
      resource_dir_(std::move(resource_dir)) {
    // Lab 1: loadDefaultTracks() is now called by Server after the HTTP probe is up.
}

std::shared_ptr<Track> UdpAudioServer::loadTrack(const std::string &file_path) {
  try {
    return prepareTrack(file_path);
  } catch (const std::exception &e) {
    // A client can upload any bytes: a bad file must fail the upload, not the server.
    std::cerr << "Track rejected: " << e.what() << "\n";
    return nullptr;
  }
}

uint16_t UdpAudioServer::registerTrack(std::shared_ptr<Track> track, uint16_t id,
                                       bool listed) {
  std::lock_guard<std::mutex> lock(tracks_mutex_);
  if (id == 0) {
    id = next_track_id_++;
  } else if (tracks_.count(id) != 0) {
    std::cerr << "Track id " << id << " already registered: " << track->path << "\n";
    return 0;
  }
  track->id = id;
  tracks_[id] = std::move(track);
  if (listed) {
    library_track_ids_.insert(id);
  }
  return id;
}

size_t UdpAudioServer::trackCount() const {
  std::lock_guard<std::mutex> lock(tracks_mutex_);
  return tracks_.size();
}

uint16_t UdpAudioServer::addTrack(const std::string &file_path) {
  auto track = prepareTrack(file_path);
  if (!track)
    return 0;

  std::lock_guard<std::mutex> lock(tracks_mutex_);
  uint16_t id = next_track_id_++;
  track->id = id;
  tracks_[id] = track;
  return id;
}

std::shared_ptr<Track>
UdpAudioServer::prepareTrack(const std::string &file_path) {
  auto track = std::make_shared<Track>();
  track->path = file_path;

  decoder_.decode(*track);

  if (!AudioEncoder::isSupportedRate(track->sample_rate)) {
    resampler_.resample(track, TARGET_RATE);
  }

  AudioEncoder encoder(track->sample_rate, track->channels);
  int samples_per_frame = (track->sample_rate * FRAME_DURATION_MS) / 1000;
  size_t total_samples = track->pcm_data.size() / track->channels;
  size_t total_frames = total_samples / samples_per_frame;

  track->opus_packets.reserve(total_frames);
  track->name = std::filesystem::path(file_path).stem().string();
  for (size_t i = 0; i < total_frames; ++i) {
    const int16_t *frame_start =
        track->pcm_data.data() + (i * samples_per_frame * track->channels);
    track->opus_packets.push_back(
        encoder.encodeFrame(frame_start, samples_per_frame));
  }

  track->pcm_data.clear();
  track->pcm_data.shrink_to_fit();

  std::cout << "Track loaded: " << file_path << " | rate=" << track->sample_rate
            << " | channels=" << track->channels << "\n";

  return track;
}

struct RoomStreamState {
  std::unique_ptr<MusicStreamer> streamer;
  std::chrono::steady_clock::time_point next_send_time;
};

void UdpAudioServer::schedulerLoop() {
  while (running) {
    auto now = std::chrono::steady_clock::now();

    {
      std::lock_guard<std::mutex> lock(active_rooms_mutex_);
      for (auto it = active_rooms_.begin(); it != active_rooms_.end();) {
        auto &state = it->second;

        if (now >= state.next_send_time) {

          // 1. Перевіряємо чи закінчився трек
          if (state.current_packet_index >= state.track->opus_packets.size()) {

            // Перемикаємо на наступний трек і передаємо поточний `now`,
            // який ми захопили на початку ітерації циклу!
            uint16_t next_track_id =
                room_manager_.advance_track(it->first, now);

            if (next_track_id == 0) {
              it = active_rooms_.erase(it);
              continue;
            }

            std::lock_guard<std::mutex> track_lock(tracks_mutex_);
            auto next_it = tracks_.find(next_track_id);

            if (next_it != tracks_.end()) {
              state.track = next_it->second;
              state.current_packet_index = 0;
              // Базова прив'язка часу для нового треку теж стає `now`
              state.next_send_time = now;

              std::cout << "Room " << it->first << " switched to track "
                        << next_track_id << "\n";
            } else {
              std::cerr << "Error: Next track " << next_track_id
                        << " not loaded.\n";
              it = active_rooms_.erase(it);
              continue;
            }
          }

          // 2. Якщо трек ще грає (або ми щойно його перемкнули), беремо пакет
          const auto &opus_data =
              state.track->opus_packets[state.current_packet_index];
          // додаю час треку всередині пакету для drift correction
          uint32_t track_position_ms =
              state.current_packet_index * FRAME_DURATION_MS;
          auto packet = MusicStreamer::buildPacket(
              state.sequence_number, opus_data, track_position_ms);

          // 3. Розсилаємо
          auto endpoints = room_manager_.get_udp_endpoints(it->first);
          for (const auto &endpoint : endpoints) {
            udp_socket_.sendTo(packet, endpoint);
          }

          // 4. Плануємо наступний кадр
          state.current_packet_index++;
          state.sequence_number++;
          state.next_send_time += std::chrono::milliseconds(FRAME_DURATION_MS);
        }
        ++it;
      }
    }

    std::this_thread::sleep_for(std::chrono::milliseconds(1));
  }
}

void UdpAudioServer::stopStreaming() { running = false; }

void UdpAudioServer::startStreaming(uint16_t room_id) {
  uint16_t track_id = room_manager_.get_current_track_id(room_id);
  if (track_id == 0) {
    std::cerr << "Cannot start streaming: room " << room_id
              << " has no tracks.\n";
    return;
  }

  std::shared_ptr<Track> track;
  {
    std::lock_guard<std::mutex> lock(tracks_mutex_);
    auto it = tracks_.find(track_id);
    if (it == tracks_.end())
      return;
    track = it->second;
  }

  auto start_time = std::chrono::steady_clock::now();

  std::lock_guard<std::mutex> lock(active_rooms_mutex_);

  PlaybackRoom state;
  state.track = track;
  state.current_packet_index = 0;
  state.sequence_number = 0;
  state.next_send_time = start_time;

  active_rooms_[room_id] = state;

  room_manager_.start_playback(room_id, start_time);

  std::cout << "Streaming started for room " << room_id << " with track "
            << track_id << "\n";
}

void UdpAudioServer::registerClient(uint32_t client_id,
                                    const udp::endpoint &endpoint) {
  room_manager_.registerUdpEndpoint(client_id, endpoint);
  std::cout << "UDP registered: client_id=" << client_id
            << " endpoint=" << endpoint.address().to_string() << ":"
            << endpoint.port() << "\n";
}

void UdpAudioServer::onVoiceStart(uint32_t client_id, uint16_t room_id) {

}

void UdpAudioServer::onVoiceStop(uint32_t client_id, uint16_t room_id) {

}

void UdpAudioServer::run() {
  std::cout << "UDP AudioServer listening...\n";
  std::thread scheduler(&UdpAudioServer::schedulerLoop, this);
  scheduler.detach();
  receiveLoop();
}

void UdpAudioServer::receiveLoop() {
  std::vector<uint8_t> buffer(4000);

  while (running) {
    udp::endpoint sender;
    size_t bytes = udp_socket_.receiveFrom(buffer, sender);

    if (bytes == 0)
      continue;

    UdpPacketType type = static_cast<UdpPacketType>(buffer[0]);

    switch (type) {
    case UdpPacketType::Registration: {
      if (bytes == 5) {
        uint32_t client_id = (static_cast<uint32_t>(buffer[1]) << 24) |
                             (static_cast<uint32_t>(buffer[2]) << 16) |
                             (static_cast<uint32_t>(buffer[3]) << 8) |
                             (static_cast<uint32_t>(buffer[4]));
        registerClient(client_id, sender);

        std::vector<uint8_t> ack(1);
        ack[0] = static_cast<uint8_t>(UdpPacketType::RegistrationAck);
        udp_socket_.sendTo(ack, sender);
      }
      break;
    }
    case UdpPacketType::Voice: {
      if (auto route_opt = handleVoicePacket(buffer, bytes, sender)) {
        for (const auto &endpoint : route_opt->endpoints) {
          udp_socket_.sendTo(route_opt->packet, endpoint);
        }
      }
      break;
    }
    default:
      break;
    }
  }
}

std::optional<VoiceRoutingResult>
UdpAudioServer::handleVoicePacket(const std::vector<uint8_t> &buffer,
                                  size_t bytes, const udp::endpoint &sender) {
  if (bytes < 9)
    return std::nullopt;

  uint32_t sender_client_id = (static_cast<uint32_t>(buffer[1]) << 24) |
                              (static_cast<uint32_t>(buffer[2]) << 16) |
                              (static_cast<uint32_t>(buffer[3]) << 8) |
                              (static_cast<uint32_t>(buffer[4]));

  uint16_t room_id = room_manager_.get_room_id_for_user(sender_client_id);
  if (room_id == 0)
    return std::nullopt;

  VoiceRoutingResult result;
  result.packet.assign(buffer.begin(), buffer.begin() + bytes);
  result.endpoints =
      room_manager_.get_udp_endpoints_except(room_id, sender_client_id);
  return result;
}

std::vector<TrackListEntry> UdpAudioServer::getTrackList() const {
  std::lock_guard<std::mutex> lock(tracks_mutex_);
  std::vector<TrackListEntry> result;
  for (const auto& [id, track] : tracks_) {
    if (default_track_ids_.find(id) == default_track_ids_.end() &&
        library_track_ids_.find(id) == library_track_ids_.end()) {
      continue;  // пропускаємо завантажені через upload
    }
    TrackListEntry element{};
    element.track_id = id;
    std::strncpy(element.filename, track->name.c_str(),
                 sizeof(element.filename) - 1);
    result.push_back(element);
  }
  return result;
}

bool UdpAudioServer::isTrackExists(uint16_t track_id) const {
  return tracks_.find(track_id) != tracks_.end();
}

void UdpAudioServer::loadDefaultTracks() {
  namespace fs = std::filesystem;

  if (!fs::exists(resource_dir_) || !fs::is_directory(resource_dir_)) {
    std::cerr << "Default tracks directory not found: " << resource_dir_ << "\n";
    return;
  }

  // Lab 1: sorted, so the default tracks get the same ids (1, 2, 3...) on every start.
  // directory_iterator order is unspecified. Persisted uploads start at id 1000.
  std::vector<fs::path> files;
  for (const auto& entry : fs::directory_iterator(resource_dir_)) {
    if (!entry.is_regular_file()) continue;
    if (entry.path().extension() != ".mp3") continue;
    files.push_back(entry.path());
  }
  std::sort(files.begin(), files.end());
  if (files.size() > 999) {
    std::cerr << "Only the first 999 default tracks are loaded (ids 1000+ belong to uploads)\n";
    files.resize(999);
  }

  for (const auto& path : files) {
    auto track = loadTrack(path.string());
    uint16_t track_id = track ? registerTrack(track, 0, false) : 0;
    if (track_id != 0) {
      std::lock_guard<std::mutex> lock(tracks_mutex_);
      default_track_ids_.insert(track_id);
      std::cout << "Default track loaded: " << path.filename()
                 << " (id=" << track_id << ")\n";
    } else {
      std::cerr << "Failed to load default track: " << path << "\n";
    }
  }
}