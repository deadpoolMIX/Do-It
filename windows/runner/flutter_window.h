#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <mfplay.h>
#include <shellapi.h>

#include <chrono>
#include <memory>

#include "win32_window.h"

struct DockAnimationClock;

class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project,
                         HWND main_window = nullptr);
  ~FlutterWindow() override;

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT message, WPARAM wparam,
                         LPARAM lparam) noexcept override;

 private:
  using Value = flutter::EncodableValue;
  using Result = flutter::MethodResult<Value>;

  void HandleCall(const flutter::MethodCall<Value>& call,
                  std::unique_ptr<Result> result);
  void Configure(const Value& options);
  void Restore(const Value& bounds);
  void ApplyDockMode();
  void UpdateAlwaysOnTop();
  void UpdateTaskbarStyle();
  void ChangeSidebar(bool expanded);
  void SaveBounds();
  void TrackDock();
  void Collapse();
  void Reveal(bool activate);
  void Hide();
  void UpdateDockHandle();
  void StartDockAnimation(bool hiding);
  void AdvanceDockAnimation();
  void FinishDockAnimation();
  void PickAudio(Result& result);
  void PickBackup(bool folder, Result& result);
  void PlayAudio(const Value& args, Result& result);
  void ShowPinned(const Value& items);
  void ConfigurePinned();
  void ReceivePinnedMessage(HWND sender, const COPYDATASTRUCT& data);
  void SendToPeer(const std::string& method, const Value& args = Value());
  void ResizePinned(int height);
  void FitPinned();
  int PinnedWidth(int pixels);
  int PinnedHeight(int width) const;
  void SizePinnedFromEdge(RECT& rect, WPARAM edge);
  int ShowPinnedMenu(bool has_task);
  void Send(const std::string& method, const Value& args = Value());
  void AddTray();
  void ShowTrayMenu();
  int Pixels(int dip);
  RECT WorkArea();

  flutter::DartProject project_;
  HWND main_window_;
  DWORD main_pid_ = 0;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  HWND pinned_window_ = nullptr;
  HANDLE pinned_process_ = nullptr;
  Value pinned_bounds_;
  Value pinned_items_;
  NOTIFYICONDATAW tray_ = {};
  HWND dock_handle_ = nullptr;
  IMFPMediaPlayer* audio_player_ = nullptr;
  RECT dock_bounds_ = {};
  std::chrono::steady_clock::time_point animation_start_;
  std::shared_ptr<DockAnimationClock> animation_clock_;
  UINT_PTR animation_serial_ = 0;
  bool animating_ = false;
  bool animation_hiding_ = false;
  bool animation_clipped_ = false;
  int animation_offset_ = 0;
  UINT taskbar_created_ = 0;
  bool configured_ = false;
  bool snap_ = true;
  bool auto_hide_ = false;
  bool main_topmost_ = false;
  bool tray_on_close_ = true;
  bool sidebar_ = false;  // The window is widened to show an external sidebar.
  bool sidebar_requested_ = false;
  bool docked_ = false;
  bool collapsed_ = false;
  bool awaiting_pointer_entry_ = false;
  bool available_ = false;
  bool held_ = false;
  bool moving_ = false;
  bool resizing_ = false;
  bool float_snap_ = true;
  bool float_auto_ = false;
  bool empty_hidden_ = false;
  int sidebar_shift_ = 0;
  int pinned_height_ = 48;
  int pinned_width_dip_ = 218;
};

#endif
