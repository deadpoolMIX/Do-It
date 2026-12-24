#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <dxgi.h>
#include <flutter/standard_message_codec.h>
#include <flutter/standard_method_codec.h>
#include <mmsystem.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <windowsx.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <optional>
#include <thread>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"

struct DockAnimationClock {
  std::atomic_bool active{true};
  std::atomic_bool frame_posted{false};
};

namespace {
using Value = flutter::EncodableValue;
constexpr UINT kTray = WM_APP + 1;
constexpr UINT kShowMain = WM_APP + 2;
constexpr UINT kHideWindow = WM_APP + 3;
constexpr UINT kStartPinned = WM_APP + 4;
constexpr UINT kExitPinned = WM_APP + 5;
constexpr UINT kSavePinnedBounds = WM_APP + 6;
constexpr UINT kDockFrame = WM_APP + 7;
constexpr ULONG_PTR kPinnedMessage = 0x446f4974;
constexpr UINT_PTR kDockTimer = 1;
constexpr UINT_PTR kAnimationTimer = 2;
constexpr int kSidebar = 196;
constexpr int kMainMin = 344;
constexpr int kPinnedWidth = 218;
constexpr int kPinnedInsets = 14;
constexpr int kPinnedRow = 34;
constexpr auto kSlideTime = std::chrono::milliseconds(170);
constexpr wchar_t kDockClass[] = L"DoItDockTab";
constexpr wchar_t kDockProperty[] = L"DoIt.DockHandle";

const Value& Field(const Value& object, const char* name) {
  static const Value empty;
  const auto* map = std::get_if<flutter::EncodableMap>(&object);
  if (!map) return empty;
  auto item = map->find(Value(name));
  return item == map->end() ? empty : item->second;
}

bool Boolean(const Value& value, bool fallback = false) {
  const auto* boolean = std::get_if<bool>(&value);
  return boolean ? *boolean : fallback;
}

int Number(const Value& value, int fallback = 0) {
  const auto* number = std::get_if<int32_t>(&value);
  return number ? *number : fallback;
}

int PinnedTaskCount(const Value& items) {
  const auto* tasks = std::get_if<flutter::EncodableList>(&Field(items, "tasks"));
  return tasks ? static_cast<int>(tasks->size()) : 0;
}

Microsoft::WRL::ComPtr<IDXGIOutput> MonitorOutput(HMONITOR monitor) {
  Microsoft::WRL::ComPtr<IDXGIFactory1> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(factory.GetAddressOf())))) return {};
  for (UINT i = 0; ; ++i) {
    Microsoft::WRL::ComPtr<IDXGIAdapter1> adapter;
    if (factory->EnumAdapters1(i, adapter.GetAddressOf()) != S_OK) break;
    for (UINT j = 0; ; ++j) {
      Microsoft::WRL::ComPtr<IDXGIOutput> output;
      if (adapter->EnumOutputs(j, output.GetAddressOf()) != S_OK) break;
      DXGI_OUTPUT_DESC description = {};
      if (SUCCEEDED(output->GetDesc(&description)) &&
          description.AttachedToDesktop && description.Monitor == monitor) {
        return output;
      }
    }
  }
  return {};
}

void RunDockClock(HWND window, HMONITOR monitor, UINT_PTR serial,
                  std::shared_ptr<DockAnimationClock> clock) {
  auto output = MonitorOutput(monitor);
  MONITORINFOEXW info = {};
  info.cbSize = sizeof(info);
  DEVMODEW mode = {};
  mode.dmSize = sizeof(mode);
  const bool found_rate = GetMonitorInfoW(monitor, reinterpret_cast<MONITORINFO*>(&info)) &&
      EnumDisplaySettingsW(info.szDevice, ENUM_CURRENT_SETTINGS, &mode) &&
      mode.dmDisplayFrequency > 1;
  const auto interval = std::chrono::microseconds(
      1000000 / (found_rate ? mode.dmDisplayFrequency : 60));
  bool in_fallback = false;
  bool fine_timer = false;
  int duplicate_blanks = 0;
  std::chrono::steady_clock::time_point last_blank;
  while (clock->active) {
    if (!output || output->WaitForVBlank() != S_OK) {
      if (!in_fallback) {
        in_fallback = true;
        output.Reset();
        fine_timer = timeBeginPeriod(1) == TIMERR_NOERROR;
      }
      std::this_thread::sleep_for(interval);
    }
    if (!clock->active) break;
    const auto now = std::chrono::steady_clock::now();
    // Some outputs return twice during the same vertical blank.
    if (output && now - last_blank < interval / 2) {
      if (++duplicate_blanks >= 8) output.Reset();
      continue;
    }
    duplicate_blanks = 0;
    last_blank = now;
    if (!clock->frame_posted.exchange(true) &&
        !PostMessageW(window, kDockFrame, serial, 0)) break;
  }
  if (fine_timer) timeEndPeriod(1);
}

LRESULT CALLBACK ResizeThroughView(HWND view, UINT message, WPARAM wparam,
                                   LPARAM lparam, UINT_PTR id, DWORD_PTR) {
  if (message == WM_NCHITTEST) {
    const HWND frame = GetParent(view);
    if (frame && SendMessageW(frame, WM_NCHITTEST, wparam, lparam) != HTCLIENT) {
      return HTTRANSPARENT;
    }
  } else if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(view, ResizeThroughView, id);
  }
  return DefSubclassProc(view, message, wparam, lparam);
}

std::filesystem::path LocalDataDirectory() {
  PWSTR buffer = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &buffer))) return {};
  const auto path = std::filesystem::path(buffer) / L"Do It";
  CoTaskMemFree(buffer);
  return path;
}

LRESULT CALLBACK DockProc(HWND hwnd, UINT message, WPARAM wp, LPARAM lp) {
  if (message == WM_PAINT) {
    PAINTSTRUCT paint = {};
    HDC dc = BeginPaint(hwnd, &paint);
    HBRUSH brush = CreateSolidBrush(RGB(118, 125, 134));
    FillRect(dc, &paint.rcPaint, brush);
    DeleteObject(brush);
    EndPaint(hwnd, &paint);
    return 0;
  }
  if (message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
  return DefWindowProcW(hwnd, message, wp, lp);
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             HWND main_window)
    : project_(project), main_window_(main_window) {
  if (main_window_) GetWindowThreadProcessId(main_window_, &main_pid_);
}

FlutterWindow::~FlutterWindow() {
  Destroy();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  if (main_window_) {
    const auto style = GetWindowLongPtrW(GetHandle(), GWL_EXSTYLE);
    SetWindowLongPtrW(GetHandle(), GWL_EXSTYLE,
                      (style & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW);
  }
  SetWindowPos(GetHandle(), nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
  const int corner = DWMWCP_ROUND;
  DwmSetWindowAttribute(GetHandle(), DWMWA_WINDOW_CORNER_PREFERENCE,
                        &corner, sizeof(corner));
  const COLORREF border = DWMWA_COLOR_NONE;
  DwmSetWindowAttribute(GetHandle(), DWMWA_BORDER_COLOR, &border, sizeof(border));

  const RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right, frame.bottom, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  channel_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "doit/platform",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleCall(call, std::move(result));
  });
  const auto view = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(view);
  SetWindowSubclass(view, ResizeThroughView, 1, 0);
  SetTimer(GetHandle(), kDockTimer, 16, nullptr);
  if (!main_window_) {
    taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
    AddTray();
    flutter_controller_->engine()->SetNextFrameCallback([this]() {
      available_ = true;
      if (!collapsed_) Show();
    });
  }
  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  if (animation_clock_) animation_clock_->active = false;
  animation_clock_.reset();
  if (pinned_process_) {
    if (pinned_window_) PostMessageW(pinned_window_, kExitPinned, 0, 0);
    CloseHandle(pinned_process_);
    pinned_process_ = nullptr;
    pinned_window_ = nullptr;
  }
  if (tray_.hWnd) {
    Shell_NotifyIconW(NIM_DELETE, &tray_);
    tray_.hWnd = nullptr;
  }
  if (dock_handle_) {
    DestroyWindow(dock_handle_);
    dock_handle_ = nullptr;
  }
  if (audio_player_) {
    audio_player_->Shutdown();
    audio_player_->Release();
    audio_player_ = nullptr;
  }
  channel_.reset();
  flutter_controller_.reset();
  Win32Window::OnDestroy();
}

void FlutterWindow::HandleCall(const flutter::MethodCall<Value>& call,
                               std::unique_ptr<Result> result) {
  const auto& method = call.method_name();
  const Value args = call.arguments() ? *call.arguments() : Value();
  if (method == "dataDirectory") {
    const auto path = LocalDataDirectory();
    if (path.empty()) {
      result->Error("data-directory", "Unable to find LocalAppData");
      return;
    }
    result->Success(Value(Utf8FromUtf16(path.c_str())));
    return;
  }
  if (method == "lanAddress") {
    const auto address = PreferredLanAddress();
    result->Success(address.empty() ? Value() : Value(address));
    return;
  } else if (method == "configure") {
    Configure(args);
  } else if (method == "hold") {
    held_ = Boolean(args);
  } else if (method == "drag") {
    ReleaseCapture();
    POINT cursor = {};
    GetCursorPos(&cursor);
    PostMessageW(GetHandle(), WM_NCLBUTTONDOWN, HTCAPTION,
                 MAKELPARAM(cursor.x, cursor.y));
  } else if (method == "minimize") {
    if (docked_ && auto_hide_ && !main_window_) Collapse();
    else ShowWindow(GetHandle(), SW_MINIMIZE);
  } else if (method == "close") {
    PostMessageW(GetHandle(), kHideWindow, 0, 0);
  } else if (method == "showPinned") {
    ShowPinned(args);
  } else if (method == "pinnedReady" && main_window_) {
    SendToPeer("ready");
  } else if (method == "pinnedData") {
    pinned_items_ = args;
    SendToPeer(method, args);
  } else if (method == "pinnedUndo") {
    SendToPeer(method, args);
  } else if (method == "resizePinned" && main_window_) {
    ResizePinned(Number(args, kPinnedInsets));
  } else if (method == "pinnedEmpty" && main_window_) {
    if (available_ && PinnedTaskCount(pinned_items_) == 0) {
      empty_hidden_ = true;
      Hide();
    }
  } else if (method == "pinnedMenu" && main_window_) {
    result->Success(Value(ShowPinnedMenu(Boolean(args))));
    return;
  } else if (method == "pinnedAction" && main_window_) {
    const auto* action = std::get_if<std::string>(&Field(args, "action"));
    if (action && *action == "open") AllowSetForegroundWindow(main_pid_);
    SendToPeer(method, args);
  } else if (method == "bell") {
    PlayAudio(args, *result);
    return;
  } else if (method == "chooseBell") {
    PickAudio(*result);
    return;
  } else if (method == "backupFile") {
    PickBackup(false, *result);
    return;
  } else if (method == "chooseBackupFolder") {
    PickBackup(true, *result);
    return;
  } else {
    result->NotImplemented();
    return;
  }
  result->Success();
}

void FlutterWindow::PickAudio(Result& result) {
  IFileOpenDialog* picker = nullptr;
  HRESULT status = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
      CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&picker));
  if (FAILED(status)) {
    result.Error("audio", "Audio file picker unavailable");
    return;
  }
  const COMDLG_FILTERSPEC filters[] = {
    {L"音频文件", L"*.wav;*.mp3;*.m4a;*.aac;*.wma;*.flac"},
    {L"所有文件", L"*.*"},
  };
  picker->SetFileTypes(ARRAYSIZE(filters), filters);
  picker->SetTitle(L"选择提示音");
  status = picker->Show(GetHandle());
  IShellItem* item = nullptr;
  PWSTR raw = nullptr;
  if (SUCCEEDED(status)) status = picker->GetResult(&item);
  if (SUCCEEDED(status)) status = item->GetDisplayName(SIGDN_FILESYSPATH, &raw);
  if (item) item->Release();
  picker->Release();
  if (status == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    result.Success();
    return;
  }
  if (FAILED(status) || !raw) {
    result.Error("audio", "Unable to read the selected audio");
    return;
  }
  const std::filesystem::path source(raw);
  CoTaskMemFree(raw);
  const auto folder = LocalDataDirectory() / L"audio";
  const auto destination = folder /
      (L"chime-" + std::to_wstring(GetTickCount64()) + source.extension().wstring());
  std::error_code error;
  std::filesystem::create_directories(folder, error);
  if (!error) std::filesystem::copy_file(source, destination, error);
  if (error) {
    result.Error("audio", "Unable to copy the selected audio");
    return;
  }
  result.Success(Value(flutter::EncodableMap{
    {Value("name"), Value(Utf8FromUtf16(source.filename().c_str()))},
    {Value("path"), Value(Utf8FromUtf16(destination.c_str()))},
  }));
}

void FlutterWindow::PickBackup(bool folder, Result& result) {
  Microsoft::WRL::ComPtr<IFileDialog> picker;
  const HRESULT created = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
      CLSCTX_INPROC_SERVER, IID_PPV_ARGS(picker.GetAddressOf()));
  if (FAILED(created)) {
    result.Error("backup", "Unable to open file picker");
    return;
  }
  FILEOPENDIALOGOPTIONS options = 0;
  picker->GetOptions(&options);
  picker->SetOptions(options | FOS_FORCEFILESYSTEM |
      (folder ? FOS_PICKFOLDERS : FOS_FILEMUSTEXIST));
  if (!folder) {
    const COMDLG_FILTERSPEC filters[] = {{L"JSON 备份", L"*.json"}};
    picker->SetFileTypes(ARRAYSIZE(filters), filters);
  }
  picker->SetTitle(folder ? L"选择 Do It 备份文件夹" : L"导入 Do It 备份");

  HRESULT status = picker->Show(GetHandle());
  if (status == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    result.Success();
    return;
  }
  Microsoft::WRL::ComPtr<IShellItem> item;
  PWSTR path = nullptr;
  if (SUCCEEDED(status)) status = picker->GetResult(item.GetAddressOf());
  if (SUCCEEDED(status)) status = item->GetDisplayName(SIGDN_FILESYSPATH, &path);
  if (FAILED(status) || !path) {
    result.Error("backup", "Unable to select the backup file");
    return;
  }
  const std::filesystem::path file_path(path);
  CoTaskMemFree(path);

  if (folder) {
    const auto selected = Utf8FromUtf16(file_path.c_str());
    result.Success(Value(flutter::EncodableMap{
        {Value("path"), Value(selected)}, {Value("label"), Value(selected)},
    }));
    return;
  }
  std::ifstream file(file_path, std::ios::binary);
  if (!file) {
    result.Error("backup", "Unable to read the backup file");
    return;
  }
  std::vector<uint8_t> bytes{
      std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
  if (file.bad()) result.Error("backup", "Unable to read the backup file");
  else result.Success(Value(std::move(bytes)));
}

void FlutterWindow::PlayAudio(const Value& args, Result& result) {
  const auto* path = std::get_if<std::string>(&Field(args, "path"));
  const auto* preset = std::get_if<std::string>(&Field(args, "preset"));
  const auto* volume = std::get_if<double>(&Field(args, "volume"));
  if (audio_player_) {
    audio_player_->Shutdown();
    audio_player_->Release();
    audio_player_ = nullptr;
  }
  if (volume && *volume == 0) {
    result.Success();
    return;
  }
  wchar_t executable[MAX_PATH] = {};
  GetModuleFileNameW(nullptr, executable, MAX_PATH);
  const wchar_t* asset = L"bell.wav";
  if (preset && *preset == "bright") asset = L"chime_bright.wav";
  if (preset && *preset == "soft") asset = L"chime_soft.wav";
  const auto media = path
      ? std::filesystem::u8path(*path)
      : std::filesystem::path(executable).parent_path() /
          L"data/flutter_assets/assets" / asset;
  HRESULT status = MFPCreateMediaPlayer(
      media.c_str(), FALSE, 0, nullptr, nullptr, &audio_player_);
  if (SUCCEEDED(status)) status = audio_player_->SetVolume(static_cast<float>(volume ? *volume : 0.4));
  if (SUCCEEDED(status)) status = audio_player_->Play();
  if (FAILED(status)) {
    result.Error("audio", "Unable to play the audio file");
  } else {
    result.Success();
  }
}

void FlutterWindow::Configure(const Value& options) {
  snap_ = Boolean(Field(options, "mainSnap"), true);
  auto_hide_ = Boolean(Field(options, "mainAuto"));
  main_topmost_ = Boolean(Field(options, "mainTopmost"));
  tray_on_close_ = Boolean(Field(options, "minimizeToTray"), true);
  float_snap_ = Boolean(Field(options, "floatSnap"), true);
  float_auto_ = Boolean(Field(options, "floatAuto"));
  pinned_bounds_ = Field(options, "floatBounds");
  if (!snap_) docked_ = false;
  const bool show_sidebar = Boolean(Field(options, "side"));
  if (configured_) {
    ChangeSidebar(show_sidebar);
  } else {
    const auto& bounds = Field(options, "mainBounds");
    if (std::holds_alternative<flutter::EncodableMap>(bounds)) {
      sidebar_ = Boolean(Field(bounds, "sidebar"));
      Restore(bounds);
    }
    ChangeSidebar(show_sidebar);
    configured_ = true;
  }
  ApplyDockMode();
  ConfigurePinned();
}

int FlutterWindow::Pixels(int dip) {
  return MulDiv(dip, GetDpiForWindow(GetHandle()), 96);
}

RECT FlutterWindow::WorkArea() {
  MONITORINFO info = {sizeof(info)};
  GetMonitorInfoW(MonitorFromWindow(GetHandle(), MONITOR_DEFAULTTONEAREST), &info);
  return info.rcWork;
}

void FlutterWindow::Restore(const Value& bounds) {
  if (!std::holds_alternative<flutter::EncodableMap>(bounds)) return;
  RECT rect = {
      Number(Field(bounds, "left")), Number(Field(bounds, "top")), 0, 0};
  if (main_window_) {
    pinned_width_dip_ = std::max(kPinnedWidth,
        Number(Field(bounds, "pinnedWidthDip"), kPinnedWidth));
  }
  const int width = main_window_
      ? Pixels(pinned_width_dip_)
      : std::max(Number(Field(bounds, "width"), Pixels(404)),
                 Pixels(kMainMin + (sidebar_ ? kSidebar : 0)));
  const int height = main_window_ ? PinnedHeight(width)
      : std::max(Number(Field(bounds, "height"), Pixels(640)), Pixels(336));
  rect.right = rect.left + width;
  rect.bottom = rect.top + height;
  MONITORINFO monitor = {sizeof(monitor)};
  GetMonitorInfoW(MonitorFromRect(&rect, MONITOR_DEFAULTTONEAREST), &monitor);
  const auto work = monitor.rcWork;
  const int w = std::clamp(width, 1, static_cast<int>(work.right - work.left));
  const int h = std::clamp(height, 1, static_cast<int>(work.bottom - work.top));
  const int x = std::clamp(static_cast<int>(rect.left), static_cast<int>(work.left),
                           static_cast<int>(work.right) - w);
  docked_ = snap_ && Boolean(Field(bounds, "docked"));
  const int y = docked_ ? work.top : std::clamp(static_cast<int>(rect.top),
      static_cast<int>(work.top), static_cast<int>(work.bottom) - h);
  sidebar_shift_ = Number(Field(bounds, "sidebarShift"));
  SetWindowPos(GetHandle(), nullptr, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
  if (main_window_) FitPinned();
}

void FlutterWindow::ChangeSidebar(bool expanded) {
  sidebar_requested_ = expanded;
  const bool external = expanded && !docked_;
  if (sidebar_ == external) return;
  if (animating_) FinishDockAnimation();
  RECT rect = {};
  GetWindowRect(GetHandle(), &rect);
  const int size = Pixels(kSidebar);
  const auto work = WorkArea();
  int x = rect.left;
  int width = rect.right - rect.left;
  if (external) {
    x = std::max(static_cast<int>(work.left), x - size);
    sidebar_shift_ = x - (rect.left - size);
    width += size;
  } else {
    x += size - sidebar_shift_;
    sidebar_shift_ = 0;
    width -= size;
  }
  sidebar_ = external;
  width = std::min(std::max(width, Pixels(kMainMin + (sidebar_ ? kSidebar : 0))),
                   static_cast<int>(work.right - work.left));
  x = std::min(x, static_cast<int>(work.right) - width);
  SetWindowPos(GetHandle(), nullptr, x, rect.top, width, rect.bottom - rect.top,
               SWP_NOZORDER | SWP_NOACTIVATE);
  if (collapsed_) UpdateDockHandle();
}

void FlutterWindow::ApplyDockMode() {
  if (animating_) FinishDockAnimation();
  if (!docked_ || !auto_hide_) awaiting_pointer_entry_ = false;
  if (!main_window_) UpdateTaskbarStyle();
  UpdateAlwaysOnTop();
  if (collapsed_) {
    if (!docked_ || !auto_hide_) Reveal(false);
    else UpdateDockHandle();
  }
  if (configured_) SaveBounds();
}

void FlutterWindow::UpdateAlwaysOnTop() {
  const bool topmost = main_window_ || main_topmost_ || (docked_ && auto_hide_);
  SetWindowPos(GetHandle(), topmost ? HWND_TOPMOST : HWND_NOTOPMOST,
               0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

void FlutterWindow::UpdateTaskbarStyle() {
  const HWND hwnd = GetHandle();
  const auto style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
  const bool drawer = docked_ && auto_hide_;
  const auto updated = drawer ? (style & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW
                              : (style & ~WS_EX_TOOLWINDOW) | WS_EX_APPWINDOW;
  if (updated == style) return;

  // The shell re-evaluates taskbar eligibility when a window is shown.
  const bool visible = IsWindowVisible(hwnd);
  const bool active = GetForegroundWindow() == hwnd;
  if (visible) ShowWindow(hwnd, SW_HIDE);
  SetWindowLongPtrW(hwnd, GWL_EXSTYLE, updated);
  SetWindowPos(hwnd, nullptr, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE |
      SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  if (visible) ShowWindow(hwnd, active ? SW_SHOW : SW_SHOWNA);
}

void FlutterWindow::SaveBounds() {
  if (!GetHandle() || IsIconic(GetHandle())) return;
  RECT rect = {};
  if (animating_) rect = dock_bounds_;
  else GetWindowRect(GetHandle(), &rect);
  flutter::EncodableMap bounds = {
      {Value("name"), Value(main_window_ ? "floatBounds" : "mainBounds")},
      {Value("left"), Value(static_cast<int>(rect.left))},
      {Value("top"), Value(static_cast<int>(rect.top))},
      {Value("width"), Value(static_cast<int>(rect.right - rect.left))},
      {Value("height"), Value(static_cast<int>(rect.bottom - rect.top))},
      {Value("docked"), Value(docked_)},
      {Value("sidebar"), Value(sidebar_)},
      {Value("sidebarShift"), Value(sidebar_shift_)},
  };
  if (main_window_) bounds.emplace(Value("pinnedWidthDip"), Value(pinned_width_dip_));
  if (main_window_) SendToPeer("bounds", Value(bounds));
  else Send("bounds", Value(bounds));
}

void FlutterWindow::UpdateDockHandle() {
  if (!dock_handle_) {
    WNDCLASSW window_class = {};
    window_class.hInstance = GetModuleHandleW(nullptr);
    window_class.lpfnWndProc = DockProc;
    window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    window_class.lpszClassName = kDockClass;
    RegisterClassW(&window_class);
    dock_handle_ = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
        kDockClass, L"Do It", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr,
        window_class.hInstance, nullptr);
  }
  if (!dock_handle_) return;
  SetPropW(GetHandle(), kDockProperty, dock_handle_);
  RECT rect = {};
  GetWindowRect(GetHandle(), &rect);
  const auto work = WorkArea();
  const int width = Pixels(main_window_ ? 52 : 76);
  const int side = sidebar_ ? Pixels(kSidebar) : 0;
  const int height = Pixels(8);
  int x = (rect.left + rect.right + side - width) / 2;
  const auto neighbor = main_window_ ? main_window_ : pinned_window_;
  const auto neighbor_tab = neighbor ? static_cast<HWND>(GetPropW(neighbor, kDockProperty)) : nullptr;
  if (neighbor_tab && IsWindowVisible(neighbor_tab)) {
    RECT other = {};
    GetWindowRect(neighbor_tab, &other);
    if (other.top == work.top && x < other.right && x + width > other.left) {
      x = other.right + Pixels(8) + width <= work.right
          ? other.right + Pixels(8) : other.left - Pixels(8) - width;
    }
  }
  x = std::clamp(x, static_cast<int>(work.left), static_cast<int>(work.right) - width);
  SetWindowPos(dock_handle_, HWND_TOPMOST, x, work.top, width, height,
               SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

void FlutterWindow::Collapse() {
  awaiting_pointer_entry_ = false;
  UpdateDockHandle();
  if (dock_handle_) StartDockAnimation(true);
}

void FlutterWindow::Reveal(bool activate) {
  available_ = true;
  if (animating_) FinishDockAnimation();
  const bool animate = collapsed_ && !activate && docked_ && auto_hide_;
  awaiting_pointer_entry_ = activate && docked_ && auto_hide_;
  collapsed_ = false;
  if (dock_handle_) ShowWindow(dock_handle_, SW_HIDE);
  if (IsIconic(GetHandle())) {
    ShowWindow(GetHandle(), SW_RESTORE);
  } else if (animate) {
    StartDockAnimation(false);
  } else {
    ShowWindow(GetHandle(), activate ? SW_SHOW : SW_SHOWNOACTIVATE);
  }
  UpdateAlwaysOnTop();
  if (activate) SetForegroundWindow(GetHandle());
  if (!animate && flutter_controller_) flutter_controller_->ForceRedraw();
}

void FlutterWindow::Hide() {
  if (animating_) FinishDockAnimation();
  available_ = false;
  collapsed_ = false;
  awaiting_pointer_entry_ = false;
  if (dock_handle_) ShowWindow(dock_handle_, SW_HIDE);
  ShowWindow(GetHandle(), SW_HIDE);
}

void FlutterWindow::StartDockAnimation(bool hiding) {
  GetWindowRect(GetHandle(), &dock_bounds_);
  const int height = dock_bounds_.bottom - dock_bounds_.top;
  const RECT above = {dock_bounds_.left, dock_bounds_.top - height,
                      dock_bounds_.right, dock_bounds_.top};
  // The compositor clips off-screen windows. Add a region only if the slide
  // would otherwise pass over a taskbar at the top or another display.
  animation_clipped_ = MonitorFromRect(&above, MONITOR_DEFAULTTONULL) != nullptr;
  animation_hiding_ = hiding;
  animation_offset_ = -1;
  animating_ = true;
  animation_start_ = std::chrono::steady_clock::now();
  AdvanceDockAnimation();
  if (!hiding) ShowWindow(GetHandle(), SW_SHOWNOACTIVATE);
  animation_clock_ = std::make_shared<DockAnimationClock>();
  const auto hwnd = GetHandle();
  std::thread(RunDockClock, hwnd, MonitorFromRect(&dock_bounds_, MONITOR_DEFAULTTONEAREST),
              ++animation_serial_, animation_clock_).detach();
  SetTimer(hwnd, kAnimationTimer, static_cast<UINT>(kSlideTime.count()) + 50, nullptr);
}

void FlutterWindow::AdvanceDockAnimation() {
  using Seconds = std::chrono::duration<double>;
  const auto elapsed = std::chrono::steady_clock::now() - animation_start_;
  if (elapsed >= kSlideTime) {
    FinishDockAnimation();
    return;
  }
  const double t = Seconds(elapsed) / Seconds(kSlideTime);
  const double eased = t * t * (3.0 - 2.0 * t);
  const int height = dock_bounds_.bottom - dock_bounds_.top;
  const int offset = static_cast<int>(height * (animation_hiding_ ? eased : 1.0 - eased));
  if (offset == animation_offset_) return;
  animation_offset_ = offset;
  const auto hwnd = GetHandle();
  if (animation_clipped_) {
    const auto region = CreateRectRgn(0, offset, dock_bounds_.right - dock_bounds_.left, height);
    if (!SetWindowRgn(hwnd, region, FALSE)) DeleteObject(region);
  }
  SetWindowPos(hwnd, nullptr, dock_bounds_.left, dock_bounds_.top - offset, 0, 0,
      SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSENDCHANGING);
}

void FlutterWindow::FinishDockAnimation() {
  const auto hwnd = GetHandle();
  KillTimer(hwnd, kAnimationTimer);
  if (animation_clock_) animation_clock_->active = false;
  animation_clock_.reset();
  if (animation_hiding_) ShowWindow(hwnd, SW_HIDE);
  SetWindowPos(hwnd, nullptr, dock_bounds_.left, dock_bounds_.top, 0, 0,
      SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSENDCHANGING);
  if (animation_clipped_) SetWindowRgn(hwnd, nullptr, FALSE);
  collapsed_ = animation_hiding_;
  animating_ = false;
}

void FlutterWindow::TrackDock() {
  if (animating_ || !available_ || !docked_ || !auto_hide_ || moving_ ||
      IsIconic(GetHandle())) return;
  POINT cursor = {};
  RECT rect = {};
  if (!GetCursorPos(&cursor) ||
      !GetWindowRect(collapsed_ ? dock_handle_ : GetHandle(), &rect)) return;
  const bool inside = PtInRect(&rect, cursor);
  if (collapsed_) {
    if (inside) Reveal(false);
    return;
  }
  if (inside) {
    awaiting_pointer_entry_ = false;
  } else if (!awaiting_pointer_entry_ && !held_ &&
             !(GetAsyncKeyState(VK_LBUTTON) & 0x8000)) {
    Collapse();
  }
}

void FlutterWindow::ShowPinned(const Value& items) {
  pinned_items_ = items;
  if (PinnedTaskCount(items) == 0) return;
  if (pinned_process_ && WaitForSingleObject(pinned_process_, 0) == WAIT_TIMEOUT) {
    SendToPeer("pinnedData", items);
    SendToPeer("show");
    return;
  }
  if (pinned_process_) CloseHandle(pinned_process_);
  pinned_process_ = nullptr;
  pinned_window_ = nullptr;

  // ANGLE caches Direct3D rendering state across engines in one process.
  std::wstring executable(32768, L'\0');
  const auto length = GetModuleFileNameW(nullptr, executable.data(),
                                          static_cast<DWORD>(executable.size()));
  if (!length || length == executable.size()) return;
  executable.resize(length);
  std::wstring command = L"\"" + executable + L"\" --pinned-host " +
                         std::to_wstring(reinterpret_cast<uintptr_t>(GetHandle()));
  STARTUPINFOW startup = {sizeof(startup)};
  PROCESS_INFORMATION process = {};
  if (CreateProcessW(executable.c_str(), command.data(), nullptr, nullptr, FALSE,
                     0, nullptr, nullptr, &startup, &process)) {
    CloseHandle(process.hThread);
    pinned_process_ = process.hProcess;
  }
}

void FlutterWindow::ConfigurePinned() {
  SendToPeer("configure", Value(flutter::EncodableMap{
      {Value("snap"), Value(float_snap_)},
      {Value("autoHide"), Value(float_auto_)},
      {Value("bounds"), pinned_bounds_},
      {Value("count"), Value(PinnedTaskCount(pinned_items_))},
  }));
}

void FlutterWindow::SendToPeer(const std::string& method, const Value& args) {
  const auto target = main_window_ ? main_window_ : pinned_window_;
  if (!target) return;
  DWORD target_pid = 0;
  const DWORD expected = main_window_ ? main_pid_ : GetProcessId(pinned_process_);
  if (!GetWindowThreadProcessId(target, &target_pid) || target_pid != expected) return;
  const auto payload = flutter::StandardMessageCodec::GetInstance().EncodeMessage(
      Value(flutter::EncodableList{Value(method), args}));
  COPYDATASTRUCT data = {kPinnedMessage, static_cast<DWORD>(payload->size()), payload->data()};
  SendMessageTimeoutW(target, WM_COPYDATA, reinterpret_cast<WPARAM>(GetHandle()),
                      reinterpret_cast<LPARAM>(&data),
                      SMTO_ABORTIFHUNG | SMTO_ERRORONEXIT, 250, nullptr);
}

void FlutterWindow::ReceivePinnedMessage(HWND sender, const COPYDATASTRUCT& data) {
  if (data.dwData != kPinnedMessage || !data.cbData || !sender) return;
  DWORD sender_pid = 0;
  GetWindowThreadProcessId(sender, &sender_pid);
  if (main_window_) {
    if (sender != main_window_ || sender_pid != main_pid_) return;
  } else if (!pinned_process_ || sender_pid != GetProcessId(pinned_process_) ||
             (pinned_window_ && sender != pinned_window_)) {
    return;
  }
  const auto payload = flutter::StandardMessageCodec::GetInstance().DecodeMessage(
      static_cast<const uint8_t*>(data.lpData), data.cbData);
  if (!payload) return;
  const auto* parts = std::get_if<flutter::EncodableList>(payload.get());
  if (!parts || parts->size() != 2) return;
  const auto* method = std::get_if<std::string>(&(*parts)[0]);
  if (!method) return;
  const auto& args = (*parts)[1];

  if (main_window_) {
    if (*method == "configure") {
      snap_ = Boolean(Field(args, "snap"), true);
      auto_hide_ = Boolean(Field(args, "autoHide"));
      if (!snap_) docked_ = false;
      if (!configured_) {
        MONITORINFO monitor = {sizeof(monitor)};
        GetMonitorInfoW(MonitorFromWindow(main_window_, MONITOR_DEFAULTTONEAREST), &monitor);
        const auto work = monitor.rcWork;
        pinned_height_ = kPinnedInsets +
            kPinnedRow * std::clamp(Number(Field(args, "count")), 1, 8);
        SetWindowPos(GetHandle(), nullptr,
                     std::max(work.left, work.right - Pixels(kPinnedWidth + 24)),
                     work.top + Pixels(48), Pixels(kPinnedWidth), Pixels(pinned_height_),
                     SWP_NOZORDER | SWP_NOACTIVATE);
        Restore(Field(args, "bounds"));
        configured_ = true;
      }
      // Report bounds after replying to the main window's synchronous message.
      PostMessageW(GetHandle(), kSavePinnedBounds, 0, 0);
    } else if (*method == "show") {
      empty_hidden_ = false;
      Reveal(false);
    } else if (*method == "pinnedData") {
      pinned_items_ = args;
      Send(*method, args);
      if (empty_hidden_ && PinnedTaskCount(args) != 0) {
        empty_hidden_ = false;
        Reveal(false);
      }
    } else if (*method == "pinnedUndo") {
      Send(*method, args);
    }
  } else if (*method == "ready") {
    pinned_window_ = sender;
    PostMessageW(GetHandle(), kStartPinned, 0, 0);
  } else if (*method == "bounds") {
    pinned_bounds_ = args;
    Send(*method, args);
  } else if (*method == "pinnedHidden") {
    Send(*method, args);
  } else if (*method == "pinnedAction") {
    const auto* action = std::get_if<std::string>(&Field(args, "action"));
    if (action && *action == "open") Reveal(true);
    Send(*method, args);
  }
}

void FlutterWindow::ResizePinned(int height) {
  pinned_height_ = std::max(height, kPinnedInsets);
  if (!moving_) FitPinned();
}

int FlutterWindow::PinnedWidth(int pixels) {
  const auto work = WorkArea();
  const int max_width = std::max(1, static_cast<int>(std::min(
      work.right - work.left, (work.bottom - work.top) * kPinnedWidth / pinned_height_)));
  return std::clamp(pixels, std::min(Pixels(kPinnedWidth), max_width), max_width);
}

int FlutterWindow::PinnedHeight(int width) const {
  return std::max(1, MulDiv(width, pinned_height_, kPinnedWidth));
}

void FlutterWindow::FitPinned() {
  const auto work = WorkArea();
  const int width = PinnedWidth(Pixels(pinned_width_dip_));
  const int height = PinnedHeight(width);
  RECT rect = {};
  if (animating_) rect = dock_bounds_;
  else GetWindowRect(GetHandle(), &rect);
  const int x = std::clamp(static_cast<int>(rect.left), static_cast<int>(work.left),
                           static_cast<int>(work.right) - width);
  const int y = docked_ ? work.top : std::clamp(static_cast<int>(rect.top),
      static_cast<int>(work.top), static_cast<int>(work.bottom) - height);
  if (x == rect.left && y == rect.top &&
      width == rect.right - rect.left && height == rect.bottom - rect.top) return;
  if (animating_) FinishDockAnimation();
  SetWindowPos(GetHandle(), nullptr, x, y, width, height,
               SWP_NOZORDER | SWP_NOACTIVATE);
  if (collapsed_) UpdateDockHandle();
}

void FlutterWindow::SizePinnedFromEdge(RECT& rect, WPARAM edge) {
  const double ratio = static_cast<double>(pinned_height_) / kPinnedWidth;
  const int requested_width = rect.right - rect.left;
  const int requested_height = rect.bottom - rect.top;
  const bool vertical = edge == WMSZ_TOP || edge == WMSZ_BOTTOM;
  const bool horizontal = edge == WMSZ_LEFT || edge == WMSZ_RIGHT;
  const int width = PinnedWidth(static_cast<int>(std::lround(vertical
      ? requested_height / ratio
      : horizontal ? requested_width
                   : (requested_width + requested_height * ratio) / (1 + ratio * ratio))));
  const int height = PinnedHeight(width);
  if (edge == WMSZ_LEFT || edge == WMSZ_TOPLEFT || edge == WMSZ_BOTTOMLEFT) {
    rect.left = rect.right - width;
  } else {
    if (vertical) rect.left += (requested_width - width) / 2;
    rect.right = rect.left + width;
  }
  if (edge == WMSZ_TOP || edge == WMSZ_TOPLEFT || edge == WMSZ_TOPRIGHT) {
    rect.top = rect.bottom - height;
  } else {
    rect.bottom = rect.top + height;
  }
}

int FlutterWindow::ShowPinnedMenu(bool has_task) {
  POINT where = {};
  GetCursorPos(&where);
  HMENU menu = CreatePopupMenu();
  if (has_task) AppendMenuW(menu, MF_STRING, 1, L"在主窗口查看步骤");
  AppendMenuW(menu, MF_STRING, 2, L"隐藏浮窗");
  const bool was_held = held_;
  held_ = true;
  SetForegroundWindow(GetHandle());
  const int action = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY,
      where.x, where.y, 0, GetHandle(), nullptr);
  DestroyMenu(menu);
  PostMessageW(GetHandle(), WM_NULL, 0, 0);
  held_ = was_held;
  return action;
}

void FlutterWindow::Send(const std::string& method, const Value& args) {
  if (channel_) channel_->InvokeMethod(method, std::make_unique<Value>(args));
}

void FlutterWindow::AddTray() {
  tray_.cbSize = sizeof(tray_);
  tray_.hWnd = GetHandle();
  tray_.uID = 1;
  tray_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  tray_.uCallbackMessage = kTray;
  tray_.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(tray_.szTip, L"Do It");
  Shell_NotifyIconW(NIM_ADD, &tray_);
}

void FlutterWindow::ShowTrayMenu() {
  POINT where = {};
  GetCursorPos(&where);
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, 1, L"打开 Do It");
  if (PinnedTaskCount(pinned_items_) != 0) {
    AppendMenuW(menu, MF_STRING, 3, L"显示置顶浮窗");
  }
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 2, L"退出");
  SetForegroundWindow(GetHandle());
  const auto action = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY,
      where.x, where.y, 0, GetHandle(), nullptr);
  DestroyMenu(menu);
  PostMessageW(GetHandle(), WM_NULL, 0, 0);
  if (action == 1) Reveal(true);
  if (action == 2) DestroyWindow(GetHandle());
  if (action == 3) Send("showPinned");
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam) noexcept {
  switch (message) {
    case WM_COPYDATA:
      if (lparam) ReceivePinnedMessage(reinterpret_cast<HWND>(wparam),
                                       *reinterpret_cast<const COPYDATASTRUCT*>(lparam));
      return TRUE;
    case kStartPinned:
      ConfigurePinned();
      SendToPeer("pinnedData", pinned_items_);
      if (PinnedTaskCount(pinned_items_) != 0) SendToPeer("show");
      return 0;
    case kSavePinnedBounds:
      ApplyDockMode();
      return 0;
    case kExitPinned:
      if (main_window_) DestroyWindow(hwnd);
      return 0;
    case WM_DESTROY:
      RemovePropW(hwnd, kDockProperty);
      break;
    case WM_NCCALCSIZE:
      return 0;
    case WM_SYSCOMMAND:
      if ((wparam & 0xfff0) == SC_MAXIMIZE) return 0;
      break;
    case WM_NCHITTEST: {
      RECT rect = {};
      GetWindowRect(hwnd, &rect);
      const auto x = GET_X_LPARAM(lparam);
      const auto y = GET_Y_LPARAM(lparam);
      const int edge = Pixels(5);
      const bool left = x < rect.left + edge;
      const bool right = x >= rect.right - edge;
      const bool top = !docked_ && y < rect.top + edge;
      const bool bottom = y >= rect.bottom - edge;
      if (left) return top ? HTTOPLEFT : bottom ? HTBOTTOMLEFT : HTLEFT;
      if (right) return top ? HTTOPRIGHT : bottom ? HTBOTTOMRIGHT : HTRIGHT;
      if (top) return HTTOP;
      return bottom ? HTBOTTOM : HTCLIENT;
    }
    case WM_GETMINMAXINFO: {
      auto* size = reinterpret_cast<MINMAXINFO*>(lparam);
      if (main_window_) {
        size->ptMinTrackSize.x = PinnedWidth(Pixels(kPinnedWidth));
        size->ptMinTrackSize.y = PinnedHeight(size->ptMinTrackSize.x);
      } else {
        size->ptMinTrackSize.x = Pixels(kMainMin + (sidebar_ ? kSidebar : 0));
        size->ptMinTrackSize.y = Pixels(336);
      }
      return 0;
    }
    case WM_SIZING:
      if (main_window_ && lparam) {
        resizing_ = true;
        SizePinnedFromEdge(*reinterpret_cast<RECT*>(lparam), wparam);
        return TRUE;
      }
      break;
    case WM_ENTERSIZEMOVE:
      if (animating_) FinishDockAnimation();
      moving_ = true;
      break;
    case WM_EXITSIZEMOVE: {
      moving_ = false;
      const auto work = WorkArea();
      RECT rect = {};
      GetWindowRect(hwnd, &rect);
      docked_ = snap_ && std::abs(rect.top - work.top) <= Pixels(20);
      if (main_window_) {
        if (resizing_) pinned_width_dip_ = std::max(kPinnedWidth,
            MulDiv(rect.right - rect.left, 96, GetDpiForWindow(hwnd)));
        resizing_ = false;
        FitPinned();
      } else if (docked_) {
        const int height = std::min(rect.bottom - rect.top, work.bottom - work.top);
        SetWindowPos(hwnd, nullptr, rect.left, work.top, rect.right - rect.left,
                     height, SWP_NOZORDER | SWP_NOACTIVATE);
      }
      sidebar_shift_ = 0;
      if (!main_window_) ChangeSidebar(sidebar_requested_);
      ApplyDockMode();
      break;
    }
    case WM_DISPLAYCHANGE:
      if (animating_) FinishDockAnimation();
      if (main_window_ && configured_) FitPinned();
      if (collapsed_) UpdateDockHandle();
      break;
    case kDockFrame:
      if (animation_clock_ && wparam == animation_serial_) {
        animation_clock_->frame_posted = false;
        AdvanceDockAnimation();
      }
      return 0;
    case WM_TIMER:
      if (wparam == kDockTimer) {
        if (main_window_) {
          DWORD pid = 0;
          if (!GetWindowThreadProcessId(main_window_, &pid) || pid != main_pid_) {
            DestroyWindow(hwnd);
            return 0;
          }
        }
        TrackDock();
      }
      if (wparam == kAnimationTimer && animating_) FinishDockAnimation();
      return 0;
    case kShowMain:
      Reveal(true);
      return 0;
    case kTray:
      if (lparam == WM_LBUTTONUP) Reveal(true);
      if (lparam == WM_RBUTTONUP) ShowTrayMenu();
      return 0;
    case WM_CLOSE:
    case kHideWindow:
      if (main_window_) {
        empty_hidden_ = false;
        Hide();
        SendToPeer("pinnedHidden");
      } else if (tray_on_close_) {
        Hide();
      } else {
        DestroyWindow(hwnd);
      }
      return 0;
    case WM_FONTCHANGE:
      if (flutter_controller_) flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }
  if (taskbar_created_ && message == taskbar_created_) AddTray();
  if (flutter_controller_) {
    const auto result = flutter_controller_->HandleTopLevelWindowProc(
        hwnd, message, wparam, lparam);
    if (result) return *result;
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
