#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr char kTrayChannelName[] =
    "io.github.shido275.obtainiumnexus/desktop_tray";
constexpr UINT kTrayShowCommand = 1;
constexpr UINT kTrayQuitCommand = 2;

std::wstring Utf8ToWide(const std::string& value) {
  if (value.empty()) return std::wstring();
  int size = MultiByteToWideChar(CP_UTF8, 0, value.c_str(),
                                 static_cast<int>(value.size()), nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring result(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.c_str(),
                      static_cast<int>(value.size()), result.data(), size);
  return result;
}

const std::string* GetStringArgument(const flutter::EncodableMap& args,
                                     const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return nullptr;
  return std::get_if<std::string>(&it->second);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  if (tray_channel_) {
    tray_channel_->SetMethodCallHandler(nullptr);
    tray_channel_.reset();
  }
  RemoveTrayIcon();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  taskbar_created_message_ = RegisterWindowMessageW(L"TaskbarCreated");
  tray_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kTrayChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  tray_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleTrayMethodCall(call, std::move(result)); });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (tray_channel_) {
    tray_channel_->SetMethodCallHandler(nullptr);
    tray_channel_.reset();
  }
  RemoveTrayIcon();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::HandleTrayMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() == "setEnabled") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args) {
      result->Error("bad_args", "setEnabled expects an argument map");
      return;
    }
    auto enabled_it = args->find(flutter::EncodableValue("enabled"));
    const bool* enabled =
        enabled_it == args->end()
            ? nullptr
            : std::get_if<bool>(&enabled_it->second);
    if (!enabled) {
      result->Error("bad_args", "setEnabled expects an enabled boolean");
      return;
    }
    if (const auto* show_label = GetStringArgument(*args, "showLabel")) {
      const auto label = Utf8ToWide(*show_label);
      if (!label.empty()) tray_show_label_ = label;
    }
    if (const auto* quit_label = GetStringArgument(*args, "quitLabel")) {
      const auto label = Utf8ToWide(*quit_label);
      if (!label.empty()) tray_quit_label_ = label;
    }
    if (*enabled) {
      result->Success(flutter::EncodableValue(AddTrayIcon()));
    } else {
      RemoveTrayIcon();
      result->Success(flutter::EncodableValue(true));
    }
  } else if (call.method_name() == "showWindow") {
    ShowFromTray();
    result->Success(flutter::EncodableValue(true));
  } else {
    result->NotImplemented();
  }
}

bool FlutterWindow::AddTrayIcon() {
  if (tray_enabled_ && tray_available_) return true;
  HWND hwnd = GetHandle();
  if (!hwnd) return false;
  if (!tray_icon_) {
    tray_icon_ =
        LoadIconW(GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  }
  if (!tray_icon_) tray_icon_ = LoadIconW(nullptr, IDI_APPLICATION);
  if (!tray_icon_) return false;
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = hwnd;
  data.uID = 1;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = tray_icon_;
  lstrcpynW(data.szTip, L"Obtainium Nexus", ARRAYSIZE(data.szTip));
  if (!Shell_NotifyIconW(NIM_ADD, &data)) {
    tray_enabled_ = false;
    tray_available_ = false;
    return false;
  }
  tray_icon_data_ = data;
  tray_enabled_ = true;
  tray_available_ = true;
  return true;
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_enabled_ && tray_available_) {
    Shell_NotifyIconW(NIM_DELETE, &tray_icon_data_);
  }
  tray_enabled_ = false;
  tray_available_ = false;
  tray_icon_data_ = {};
}

bool FlutterWindow::CanHideToTray() const {
  return tray_enabled_ && tray_available_ && tray_icon_ != nullptr;
}

void FlutterWindow::ShowFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  } else {
    ShowWindow(hwnd, SW_SHOW);
  }
  SetForegroundWindow(hwnd);
}

void FlutterWindow::QuitFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  RemoveTrayIcon();
  PostMessage(hwnd, WM_CLOSE, 0, 0);
}

bool FlutterWindow::HandleTrayMessage(HWND hwnd, UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) {
  (void)wparam;
  if (taskbar_created_message_ != 0 && message == taskbar_created_message_) {
    if (tray_enabled_) {
      tray_available_ = false;
      tray_enabled_ = false;
      if (!AddTrayIcon()) {
        tray_enabled_ = false;
        tray_available_ = false;
      }
    }
    return true;
  }
  if (message == kTrayMessage) {
    const UINT tray_event = LOWORD(lparam);
    if (tray_event == WM_LBUTTONUP || tray_event == WM_LBUTTONDBLCLK) {
      ShowFromTray();
    } else if (tray_event == WM_RBUTTONUP || tray_event == WM_CONTEXTMENU) {
      HMENU menu = CreatePopupMenu();
      if (menu) {
        const wchar_t* show_label = tray_show_label_.empty()
                                        ? L"Show Obtainium Nexus"
                                        : tray_show_label_.c_str();
        const wchar_t* quit_label = tray_quit_label_.empty()
                                        ? L"Quit Obtainium Nexus"
                                        : tray_quit_label_.c_str();
        AppendMenuW(menu, MF_STRING, kTrayShowCommand, show_label);
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, kTrayQuitCommand, quit_label);
        POINT cursor;
        GetCursorPos(&cursor);
        SetForegroundWindow(hwnd);
        const UINT command = static_cast<UINT>(TrackPopupMenu(
            menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, cursor.x,
            cursor.y, 0, hwnd, nullptr));
        PostMessage(hwnd, WM_NULL, 0, 0);
        DestroyMenu(menu);
        if (command == kTrayShowCommand) {
          ShowFromTray();
        } else if (command == kTrayQuitCommand) {
          QuitFromTray();
        }
      }
    }
    return true;
  }
  if (message == WM_CLOSE && CanHideToTray()) {
    ShowWindow(hwnd, SW_HIDE);
    return true;
  }
  if (message == WM_SIZE && wparam == SIZE_MINIMIZED && CanHideToTray()) {
    ShowWindow(hwnd, SW_HIDE);
    return true;
  }
  return false;
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (HandleTrayMessage(hwnd, message, wparam, lparam)) {
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
