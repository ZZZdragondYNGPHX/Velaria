#ifndef RUNNER_DESKTOP_WEBVIEW_H_
#define RUNNER_DESKTOP_WEBVIEW_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

class DesktopWebView {
 public:
  DesktopWebView(HWND parent, HWND flutter_view,
                 flutter::BinaryMessenger* messenger);
  ~DesktopWebView();
  void ParentMoved();

 private:
  flutter::MethodChannel<flutter::EncodableValue> channel_;
#ifdef VELARIA_HAS_WEBVIEW2
  class Page;
  std::shared_ptr<Page> page_;
#endif
};

#endif  // RUNNER_DESKTOP_WEBVIEW_H_
