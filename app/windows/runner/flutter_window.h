#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Platform channel for system accent color & window dark/light sync.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      theme_channel_;

  // Platform channel for native Win32 open/save file dialogs.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      files_channel_;

  // Last monitor hosting this window, used to detect cross-monitor moves.
  HMONITOR last_monitor_ = nullptr;
  double last_refresh_rate_hz_ = 0.0;

  void SyncDisplayRefreshRate(bool force_redraw);
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
