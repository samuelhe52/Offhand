// Plays one saved recording at a time.
#pragma once

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Storage.Streams.h>

#include <memory>
#include <string>

// It lives as long as the app, which the calls from other threads rely on.
class Player {
 public:
  explicit Player(flutter::BinaryMessenger* messenger);

 private:
  using Result = std::unique_ptr<flutter::MethodResult<>>;

  // Answers with the length in seconds, or nothing if the recording is gone.
  void Load(const std::string& id, Result result);
  void Open(const winrt::Windows::Storage::Streams::IRandomAccessStream& audio);
  void Stop();
  double Position();
  void Seek(double seconds);

  flutter::MethodChannel<> channel_;
  winrt::Windows::Media::Playback::MediaPlayer player_{nullptr};
  // Grows with every load, so that a slow one cannot replace a newer one.
  int request_ = 0;
  // The load that has not been answered yet.
  Result loading_;
};
