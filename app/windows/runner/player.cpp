#include "player.h"

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Core.h>

#include <algorithm>
#include <chrono>
#include <thread>
#include <utility>

#include "core.h"

using flutter::EncodableValue;
using winrt::Windows::Foundation::TimeSpan;
using winrt::Windows::Media::Core::MediaSource;
using winrt::Windows::Media::Playback::MediaPlayer;
using winrt::Windows::Media::Playback::MediaPlayerFailedEventArgs;
using winrt::Windows::Storage::Streams::DataWriter;
using winrt::Windows::Storage::Streams::InMemoryRandomAccessStream;
using winrt::Windows::Storage::Streams::IRandomAccessStream;

using Seconds = std::chrono::duration<double>;

Player::Player(flutter::BinaryMessenger* messenger)
    : channel_(messenger, "offhand/player",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, Result result) {
    const std::string& method = call.method_name();
    if (method == "load") {
      Load(std::get<std::string>(*call.arguments()), std::move(result));
    } else if (method == "play") {
      if (player_) player_.Play();
      result->Success(EncodableValue(player_ != nullptr));
    } else if (method == "pause") {
      if (player_) player_.Pause();
      result->Success();
    } else if (method == "stop") {
      Stop();
      result->Success();
    } else if (method == "seek") {
      Seek(std::get<double>(*call.arguments()));
      result->Success();
    } else if (method == "rate") {
      if (player_) {
        player_.PlaybackSession().PlaybackRate(
            std::get<double>(*call.arguments()));
      }
      result->Success();
    } else if (method == "position") {
      result->Success(EncodableValue(Position()));
    } else {
      result->NotImplemented();
    }
  });
}

void Player::Stop() {
  ++request_;
  if (player_) player_.Close();
  player_ = nullptr;
  if (const auto waiting = std::exchange(loading_, nullptr)) {
    waiting->Success();
  }
}

double Player::Position() {
  return player_ ? Seconds(player_.PlaybackSession().Position()).count() : 0;
}

// Sent to its very end, it would report the end while it is paused.
void Player::Seek(double seconds) {
  if (!player_) return;
  const auto session = player_.PlaybackSession();
  const double last = Seconds(session.NaturalDuration()).count() - 0.05;
  session.Position(std::chrono::duration_cast<TimeSpan>(
      Seconds(std::min(seconds, std::max(0.0, last)))));
}

void Player::Load(const std::string& id, Result result) {
  Stop();
  loading_ = std::move(result);
  std::thread([this, id, request = request_] {
    size_t length = 0;
    uint8_t* bytes = oh_recording(id.c_str(), &length);
    IRandomAccessStream audio{nullptr};
    if (bytes) {
      winrt::init_apartment();
      audio = InMemoryRandomAccessStream();
      const DataWriter writer(audio);
      writer.WriteBytes({bytes, bytes + length});
      writer.StoreAsync().get();
      writer.DetachStream();
      audio.Seek(0);
      oh_free_bytes(bytes, length);
    }
    OnMainThread([this, request, audio] {
      if (request != request_) return;
      if (audio) {
        Open(audio);
      } else {
        Stop();
      }
    });
  }).detach();
}

void Player::Open(const IRandomAccessStream& audio) {
  const auto fail = [this](const std::wstring& reason) {
    const auto waiting = std::exchange(loading_, nullptr);
    Stop();
    if (waiting) waiting->Error("audio", Utf8(reason));
  };
  // Its events come from other threads, and can come late.
  const auto later = [this, request = request_](std::function<void()> work) {
    OnMainThread([this, request, work = std::move(work)] {
      if (request == request_) work();
    });
  };
  try {
    player_ = MediaPlayer();
    // Private recordings do not belong in the system's media controls.
    player_.CommandManager().IsEnabled(false);
    player_.MediaOpened([=](const auto&, const auto&) {
      later([this] {
        const Seconds length = player_.PlaybackSession().NaturalDuration();
        if (const auto waiting = std::exchange(loading_, nullptr)) {
          waiting->Success(EncodableValue(length.count()));
        }
      });
    });
    player_.MediaFailed(
        [=](const auto&, const MediaPlayerFailedEventArgs& problem) {
          later([fail, reason = std::wstring(problem.ErrorMessage())] {
            fail(reason);
          });
        });
    player_.MediaEnded([=](const auto&, const auto&) {
      later([this] { channel_.InvokeMethod("ended", nullptr); });
    });
    player_.Source(MediaSource::CreateFromStream(audio, L"audio/wav"));
  } catch (const winrt::hresult_error& problem) {
    fail(std::wstring(problem.message()));
  }
}
