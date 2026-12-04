//
//  HostGuestEntry.m
//  TequilaDash
//
//  进程入口。
//
//  ## 为什么还需要这个文件
//  宿主 UI 由 SwiftUI 的 `TequilaDashApp` 提供，而它**刻意不用 @main**：
//  进程入口必须早于 UIKit 起来，才能先装崩溃留痕（信号 + 未捕获异常）再拉起 UI。
//  所以这里保留一个极简的 `main()`：装留痕 → 调 `TDHostBoot()`（= `TequilaDashApp.main()`）。
//
//  ## 与旧版的差异
//  旧版是「双模入口」：defaults 里有 LC 的 "selected" 键就 setenv LC_HOME_PATH 后
//  调 `LiveContainerMain` 跳进访客进程（沙盒容器）。沙盒容器整套（LC 内核 /
//  TequilaDashLiveProcess 扩展 / TequilaDashLCUIAdapters / roothide / litehook /
//  fishhook）已整体移除，宿主不再有「跳访客」这条分支，也不再需要 LC 的 C 全局
//  （lcUserDefaults / lcSharedDefaults / lcAppUrlScheme / lcMainBundle / isLiveProcess）。
//  同理，「巢中巢防御层」（URLsForDirectory 兜底 / bookmarkData 重试 /
//  startAccessing 放行）原本只为内层自带 LC 的访客兜底，一并移除。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "Engine/TDConsoleLog.h"

extern void TDHostBoot(void);

/// 宿主进程的未捕获异常留痕。
///
/// 与 `CrashGuard`（信号类硬故障）互补：NSException 走的是另一条路，不装 handler 就只有
/// 系统 .ips 可看。写两处 —— `NSLog` 进系统日志、`NSUserDefaults` 的 "error" 键落盘，
/// 便于不接 Xcode 也能在下一次启动时读到上一次崩在哪。
static void TDUncaughtExceptionHandler(NSException *exception) {
    NSString *err = [NSString stringWithFormat:@"%@\nCall stack: %@",
                     exception.reason, exception.callStackSymbols];
    NSLog(@"[crash] %@", err);
    [NSUserDefaults.standardUserDefaults setObject:err forKey:@"error"];
}

int main(int argc, char *argv[]) {
    (void)argc;
    (void)argv;
    TDConsoleLogInstall();
    NSSetUncaughtExceptionHandler(&TDUncaughtExceptionHandler);
    @autoreleasepool {
        TDHostBoot();
    }
    return 0;
}
