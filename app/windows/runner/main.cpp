#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

namespace {

// 提升 Windows 定时调度精度至 1ms 并解除 Win11 进程能效降频（EcoQoS），
// 确保 120/144/165/240Hz 显示器上桌面动画与滚动稳定跑满原生刷新率。
class ScopedHighRefreshRuntime {
 public:
  ScopedHighRefreshRuntime() {
    winmm_ = ::LoadLibraryW(L"winmm.dll");
    if (winmm_) {
      auto begin_fn = reinterpret_cast<UINT(WINAPI*)(UINT)>(
          ::GetProcAddress(winmm_, "timeBeginPeriod"));
      end_fn_ = reinterpret_cast<UINT(WINAPI*)(UINT)>(
          ::GetProcAddress(winmm_, "timeEndPeriod"));
      if (begin_fn && begin_fn(1) == 0) {
        timer_armed_ = true;
      }
    }
    HMODULE kernel32 = ::GetModuleHandleW(L"kernel32.dll");
    if (kernel32) {
      using SetProcessInfoFn = BOOL(WINAPI*)(HANDLE, PROCESS_INFORMATION_CLASS,
                                             LPVOID, DWORD);
      auto set_info = reinterpret_cast<SetProcessInfoFn>(
          ::GetProcAddress(kernel32, "SetProcessInformation"));
      if (set_info) {
        PROCESS_POWER_THROTTLING_STATE throttling{};
        throttling.Version = PROCESS_POWER_THROTTLING_CURRENT_VERSION;
        throttling.ControlMask = PROCESS_POWER_THROTTLING_EXECUTION_SPEED;
        throttling.StateMask = 0;
        set_info(::GetCurrentProcess(), ProcessPowerThrottling, &throttling,
                 sizeof(throttling));
      }
    }
  }

  ~ScopedHighRefreshRuntime() {
    if (timer_armed_ && end_fn_) {
      end_fn_(1);
    }
    if (winmm_) {
      ::FreeLibrary(winmm_);
    }
  }

 private:
  HMODULE winmm_ = nullptr;
  UINT(WINAPI* end_fn_)(UINT) = nullptr;
  bool timer_armed_ = false;
};

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  ScopedHighRefreshRuntime high_refresh_runtime;
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  EnsureDesktopShortcut(command_line_arguments);

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);

  // 根据光标所在显示器的可用工作区居中窗口，并按该显示器 DPI 计算逻辑尺寸。
  POINT cursor_pt{0, 0};
  ::GetCursorPos(&cursor_pt);
  HMONITOR monitor = ::MonitorFromPoint(cursor_pt, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  double scale = 1.0;
  RECT work{0, 0, 1920, 1080};
  if (::GetMonitorInfo(monitor, &mi)) {
    work = mi.rcWork;
  }
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  if (dpi > 0) {
    scale = dpi / 96.0;
  }
  const int work_w_log = static_cast<int>((work.right - work.left) / scale);
  const int work_h_log = static_cast<int>((work.bottom - work.top) / scale);
  const unsigned int target_w =
      static_cast<unsigned int>(std::max(480, std::min(1180, work_w_log - 40)));
  const unsigned int target_h =
      static_cast<unsigned int>(std::max(600, std::min(780, work_h_log - 40)));
  const unsigned int origin_x = static_cast<unsigned int>(
      std::max(0, static_cast<int>(work.left / scale) +
                      (work_w_log - static_cast<int>(target_w)) / 2));
  const unsigned int origin_y = static_cast<unsigned int>(
      std::max(0, static_cast<int>(work.top / scale) +
                      (work_h_log - static_cast<int>(target_h)) / 2));

  Win32Window::Point origin(origin_x, origin_y);
  Win32Window::Size size(target_w, target_h);
  if (!window.Create(L"Survey GT", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
