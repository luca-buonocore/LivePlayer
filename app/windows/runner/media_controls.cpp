#include "media_controls.h"

#include <flutter/standard_method_codec.h>
#include <systemmediatransportcontrolsinterop.h>

#include <string>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

namespace {

using winrt::Windows::Foundation::AsyncStatus;
using winrt::Windows::Foundation::IAsyncOperation;
using winrt::Windows::Media::MediaPlaybackStatus;
using winrt::Windows::Media::MediaPlaybackType;
using winrt::Windows::Media::SystemMediaTransportControls;
using winrt::Windows::Media::SystemMediaTransportControlsButton;
using winrt::Windows::Media::SystemMediaTransportControlsButtonPressedEventArgs;
using winrt::Windows::Storage::StorageFile;
using winrt::Windows::Storage::Streams::RandomAccessStreamReference;

// The button names the Dart side knows.
const char* ButtonName(WPARAM button) {
  switch (static_cast<SystemMediaTransportControlsButton>(button)) {
    case SystemMediaTransportControlsButton::Play:
      return "play";
    case SystemMediaTransportControlsButton::Pause:
      return "pause";
    case SystemMediaTransportControlsButton::Stop:
      return "pause";
    case SystemMediaTransportControlsButton::Next:
      return "next";
    case SystemMediaTransportControlsButton::Previous:
      return "previous";
    default:
      return nullptr;
  }
}

std::string StringArg(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return {};
  if (auto* value = std::get_if<std::string>(&it->second)) return *value;
  return {};
}

bool BoolArg(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return false;
  if (auto* value = std::get_if<bool>(&it->second)) return *value;
  return false;
}

}  // namespace

MediaControls::MediaControls(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "liveplayer/media",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleMethodCall(call, std::move(result));
  });

  try {
    auto interop = winrt::get_activation_factory<SystemMediaTransportControls,
                                                 ISystemMediaTransportControlsInterop>();
    winrt::check_hresult(interop->GetForWindow(
        window_, winrt::guid_of<SystemMediaTransportControls>(),
        winrt::put_abi(controls_)));
    controls_.IsPlayEnabled(true);
    controls_.IsPauseEnabled(true);
    controls_.IsStopEnabled(false);
    controls_.IsNextEnabled(true);
    controls_.IsPreviousEnabled(true);
    // Shown once there is a song.
    controls_.IsEnabled(false);
    HWND target = window_;
    button_token_ = controls_.ButtonPressed(
        [target](const SystemMediaTransportControls&,
                 const SystemMediaTransportControlsButtonPressedEventArgs& e) {
          PostMessage(target, kButtonMessage, static_cast<WPARAM>(e.Button()), 0);
        });
  } catch (...) {
    // Media controls unavailable: the app works without them.
    controls_ = nullptr;
  }
}

MediaControls::~MediaControls() {
  if (controls_) {
    try {
      controls_.ButtonPressed(button_token_);
      controls_.IsEnabled(false);
    } catch (...) {
    }
  }
  channel_->SetMethodCallHandler(nullptr);
}

void MediaControls::OnButtonMessage(WPARAM button) {
  if (const char* name = ButtonName(button)) {
    channel_->InvokeMethod("button", std::make_unique<flutter::EncodableValue>(name));
  }
}

void MediaControls::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!controls_) {
    result->Success();
    return;
  }
  try {
    if (call.method_name() == "update") {
      if (auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
        Update(*args);
      }
    } else if (call.method_name() == "clear") {
      generation_->fetch_add(1);
      controls_.DisplayUpdater().ClearAll();
      controls_.PlaybackStatus(MediaPlaybackStatus::Closed);
      controls_.IsEnabled(false);
    } else {
      result->NotImplemented();
      return;
    }
  } catch (...) {
    // A failed update must not break playback.
  }
  result->Success();
}

void MediaControls::Update(const flutter::EncodableMap& args) {
  controls_.IsEnabled(true);
  controls_.IsNextEnabled(BoolArg(args, "hasNext"));
  controls_.PlaybackStatus(BoolArg(args, "playing") ? MediaPlaybackStatus::Playing
                                                     : MediaPlaybackStatus::Paused);

  // Only a new song rewrites the text and the cover.
  if (!BoolArg(args, "songChanged")) return;
  const int generation = generation_->fetch_add(1) + 1;

  auto updater = controls_.DisplayUpdater();
  updater.ClearAll();
  updater.Type(MediaPlaybackType::Music);
  auto music = updater.MusicProperties();
  music.Title(winrt::to_hstring(StringArg(args, "title")));
  music.Artist(winrt::to_hstring(StringArg(args, "artist")));
  music.AlbumArtist(winrt::to_hstring(StringArg(args, "artist")));
  music.AlbumTitle(winrt::to_hstring(StringArg(args, "album")));
  updater.Update();

  const std::string cover = StringArg(args, "cover");
  if (cover.empty()) return;
  // Loaded in the background; the window thread must not wait on it.
  auto counter = generation_;
  IAsyncOperation<StorageFile> open = StorageFile::GetFileFromPathAsync(winrt::to_hstring(cover));
  open.Completed([updater, counter, generation](const IAsyncOperation<StorageFile>& op,
                                                AsyncStatus status) {
    if (status != AsyncStatus::Completed || counter->load() != generation) return;
    try {
      updater.Thumbnail(RandomAccessStreamReference::CreateFromFile(op.GetResults()));
      updater.Update();
    } catch (...) {
    }
  });
}
