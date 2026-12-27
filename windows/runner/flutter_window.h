#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

#include "win32_window.h"
#include <shellapi.h>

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
  bool AddTrayIcon();
  void RemoveTrayIcon();
  bool CanHideToTray() const;
  void ShowFromTray();
  void QuitFromTray();
  bool HandleTrayMessage(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam);
  void HandleTrayMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  static constexpr UINT kTrayMessage = WM_APP + 101;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      tray_channel_;
  UINT taskbar_created_message_ = 0;
  NOTIFYICONDATAW tray_icon_data_{};
  bool tray_enabled_ = false;
  bool tray_available_ = false;
  HICON tray_icon_ = nullptr;
  std::wstring tray_show_label_ = L"Show Obtainium Nexus";
  std::wstring tray_quit_label_ = L"Quit Obtainium Nexus";
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
