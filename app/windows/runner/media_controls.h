#ifndef RUNNER_MEDIA_CONTROLS_H_
#define RUNNER_MEDIA_CONTROLS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <atomic>
#include <memory>

#include <winrt/Windows.Media.h>

// Windows' own media controls (the panel by the volume keys, the lock screen
// after Win+L, the media keys on the keyboard). The Dart side
// (lib/features/player/windows_media.dart) sends the song and whether it is
// playing on the `liveplayer/media` channel; the buttons come back on it.
class MediaControls {
 public:
  // Posted to the window when a button is pressed: Windows raises the event
  // on another thread, the channel must be used on the window's thread.
  static constexpr UINT kButtonMessage = WM_APP + 0x4C50;

  MediaControls(HWND window, flutter::BinaryMessenger* messenger);
  ~MediaControls();

  // Call from the window procedure with kButtonMessage's WPARAM.
  void OnButtonMessage(WPARAM button);

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void Update(const flutter::EncodableMap& args);

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  winrt::Windows::Media::SystemMediaTransportControls controls_{nullptr};
  winrt::event_token button_token_{};
  // Bumped on every song change, so a late cover does not replace a newer one.
  std::shared_ptr<std::atomic<int>> generation_ = std::make_shared<std::atomic<int>>(0);
};

#endif  // RUNNER_MEDIA_CONTROLS_H_
