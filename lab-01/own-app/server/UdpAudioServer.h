#pragma once
#include <filesystem>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>

#include "../shared/AudioEncoder.h"
#include "../shared/MusicStreamer.h"
#include "Mp3Decoder.h"
#include "Protocol.h"
#include "Resampler.h"
#include "RoomManager.h"
#include "Track.h"
#include "UdpSocket.h"

#include <optional>

struct VoiceRoutingResult {
  std::vector<uint8_t> packet;
  std::vector<udp::endpoint> endpoints;
};

struct PlaybackRoom {
  std::shared_ptr<Track> track;
  size_t current_packet_index = 0;
  uint32_t sequence_number = 0;
  std::chrono::steady_clock::time_point next_send_time;
};

class UdpAudioServer {
public:
  UdpAudioServer(unsigned short udp_port, RoomManager &room_manager,
                 std::filesystem::path resource_dir);

  uint16_t addTrack(const std::string &file_path);

  // Lab 1: decode without registering; nullptr (logged) instead of an exception.
  std::shared_ptr<Track> loadTrack(const std::string &file_path);
  // Lab 1: register under a given id (0 = next free in-memory id). `listed` puts it in
  // ListTracks. Returns the id, or 0 if that id is already taken.
  uint16_t registerTrack(std::shared_ptr<Track> track, uint16_t id, bool listed);
  // Lab 1: was called from the constructor; now Server calls it once HTTP is up.
  void loadDefaultTracks();
  size_t trackCount() const;

  void startStreaming(uint16_t room_id);

  void stopStreaming();
  void stopRoomStreaming(uint16_t room_id);

  void registerClient(uint32_t client_id, const udp::endpoint &endpoint);
  void onVoiceStart(uint32_t client_id, uint16_t room_id);
  void onVoiceStop(uint32_t client_id, uint16_t room_id);

  void run();
  std::vector<TrackListEntry> getTrackList() const;
  bool isTrackExists(uint16_t track_id) const;

private:
  void receiveLoop();
  void schedulerLoop();
  std::shared_ptr<Track> prepareTrack(const std::string &file_path);
  std::optional<VoiceRoutingResult>
  handleVoicePacket(const std::vector<uint8_t> &buffer, size_t bytes,
                    const udp::endpoint &sender);

  RoomManager &room_manager_;
  UdpSocket udp_socket_;
  Mp3Decoder decoder_;
  Resampler resampler_;

  std::unordered_map<uint16_t, std::shared_ptr<Track>> tracks_;
  uint16_t next_track_id_ = 1;
  mutable std::mutex tracks_mutex_;

  std::unordered_map<uint16_t, PlaybackRoom> active_rooms_;
  std::mutex active_rooms_mutex_;

  std::filesystem::path resource_dir_;
  std::atomic<bool> running{true};
  std::thread scheduler_thread_;

  std::unordered_set<uint16_t> default_track_ids_;
  std::unordered_set<uint16_t> library_track_ids_;  // Lab 1: persisted uploads, listed too
};
