#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

// Transport limits only. Dart decides whether the link identifies a Skill.
constexpr size_t kMaxLinkBytes = 2048 * 4;

bool FlutterWindow::IsStoreLinkArgument(const std::string& argument) {
  if (argument.size() > kMaxLinkBytes || argument.rfind("skilldeck://", 0) != 0 ||
      argument.find('\0') != std::string::npos) {
    return false;
  }
  const int length = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
      argument.data(), static_cast<int>(argument.size()), nullptr, 0);
  return length > 0 && length <= 2048;
}

void FlutterWindow::ReceiveStoreLink(const std::string& link) {
  if (listening_) {
    store_links_->InvokeMethod("open", std::make_unique<flutter::EncodableValue>(link));
  } else {
    pending_link_ = link;
  }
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
  cloud_lifecycle_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "skilldeck/cloud_lifecycle",
          &flutter::StandardMethodCodec::GetInstance());
  store_links_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "skilldeck/store_links",
      &flutter::StandardMethodCodec::GetInstance());
  store_links_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "listen") {
      result->NotImplemented();
      return;
    }
    listening_ = true;
    if (pending_link_.empty()) {
      result->Success();
    } else {
      result->Success(flutter::EncodableValue(pending_link_));
      pending_link_.clear();
    }
  });
  wake_sent_ = false;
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
  listening_ = false;
  if (store_links_) {
    store_links_->SetMethodCallHandler(nullptr);
    store_links_.reset();
  }
  cloud_lifecycle_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Restart Manager (including Inno Setup) and Windows shutdown are not user
  // window-close requests. Handle them before window_manager can intercept
  // them; a confirmed end-session must end even a tray-hidden process.
  if (message == WM_QUERYENDSESSION) {
    return TRUE;
  }
  if (message == WM_ENDSESSION) {
    if (wparam != FALSE) {
      // The native updater may be waiting for this process to release files.
      // A WM_QUIT alone can leave it alive during Flutter/plugin teardown.
      // Match the explicit tray/update exit path: OS closes handles and the
      // Workspace's journal handles any interrupted operation on next launch.
      ::ExitProcess(EXIT_SUCCESS);
    }
    return 0;
  }

  if (message == WM_COPYDATA) {
    const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
    if (data && data->dwData == kStoreLinkMessage) {
      if (!data->lpData || !data->cbData || data->cbData > kMaxLinkBytes) {
        return FALSE;
      }
      const std::string link(static_cast<const char*>(data->lpData), data->cbData);
      if (!IsStoreLinkArgument(link)) return FALSE;
      ReceiveStoreLink(link);
      return TRUE;
    }
  }

  if (message == WM_POWERBROADCAST) {
    if (wparam == PBT_APMSUSPEND) {
      wake_sent_ = false;
    } else if ((wparam == PBT_APMRESUMEAUTOMATIC ||
                wparam == PBT_APMRESUMESUSPEND) &&
               cloud_lifecycle_channel_ && !wake_sent_) {
      // Windows can report the same resume again when the user returns.
      wake_sent_ = true;
      cloud_lifecycle_channel_->InvokeMethod("wake", nullptr);
    }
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
