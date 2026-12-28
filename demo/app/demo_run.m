#import "bridging_header.h"
#import "bulk_session_lease.h"
#import "demo_target.h"
#import "remotecall/duo_milestone.h"
#import "remotecall/duo_worker_io.h"
#import "krw.h"
#import "rc_compat.h"
#import "remotecall.h"

static NSString *gDemoStatus = @"Ready";

static void DemoSetStatus(NSString *status)
{
    @synchronized (NSObject.class) {
        gDemoStatus = [status copy];
    }
}

NSString *RemoteCallStatus(void)
{
    @synchronized (NSObject.class) {
        return [gDemoStatus copy];
    }
}

static void DemoLog(NSString *line)
{
    NSLog(@"[SBInjector] %@", line);
    static NSFileHandle *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSHomeDirectory()
            stringByAppendingPathComponent:@"Documents/SpringBoardInjector.log"];
        [NSFileManager.defaultManager createFileAtPath:path
                                              contents:nil
                                            attributes:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:path];
        [handle seekToEndOfFile];
    });

    NSData *data = [[line stringByAppendingString:@"\n"]
        dataUsingEncoding:NSUTF8StringEncoding];
    @try {
        [handle writeData:data];
    } @catch (__unused NSException *exception) {
    }
}

static NSString *DemoChineseMessage(NSString *reason) {
    if (!reason.length) return @"发生未知错误，请查看 SpringBoardInjector.log。";
    if ([reason containsString:@"exception wait failed"])
        return @"等待目标线程异常超时。请先重启手机，不要连续重试。";
    if ([reason containsString:@"no thread at index"])
        return @"目标中没有这个线程序号。";
    if ([reason containsString:@"already handling"])
        return @"目标线程正在处理其他异常，已跳过该线程。";
    if ([reason containsString:@"pre-existing exception"])
        return @"目标线程已有异常状态，已跳过该线程。";
    if ([reason containsString:@"snapshot did not match"])
        return @"目标线程状态已变化，请重新运行目标应用后再试。";
    if ([reason containsString:@"invalid target"] ||
        [reason containsString:@"invalid target or library path"])
        return @"目标参数无效，请检查进程名和 dylib 绝对路径。";
    if ([reason containsString:@"KRW is not initialized"])
        return @"内核读写环境尚未初始化。";
    if ([reason containsString:@"absent from its kernel hash bucket"])
        return @"目标进程已退出或状态已变化，请重新运行目标应用。";
    if ([reason containsString:@"thread index exceeds"])
        return @"线程序号超出支持范围。";
    if ([reason containsString:@"authenticated worker"])
        return @"内核工作线程状态异常，请重启手机后再试。";

    // Preserve detailed English diagnostics in the log without showing an
    // unmapped English kernel error as the primary UI message.
    for (NSUInteger index = 0; index < reason.length; ++index) {
        unichar character = [reason characterAtIndex:index];
        if (character >= 0x4e00 && character <= 0x9fff) return reason;
    }
    return @"操作未完成，请查看 SpringBoardInjector.log 中的详细日志。";
}

static void ReportRemoteCallStage(void (^report)(DemoPhase), NSInteger stage)
{
    switch (stage) {
        case 0: report(DemoPhaseFind); break;
        case 1: report(DemoPhaseRemoteCall); break;
        case 2: report(DemoPhaseRemoteCall2); break;
        case 3: report(DemoPhaseRemoteCall3); break;
        default: break;
    }
}

static BOOL RunDuo(void (^report)(DemoPhase))
{
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });

    RCDuoWorkerIO io = {.fd = -1};
    NSError *error = nil;
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
    BOOL passed = attached && krw_duo_remote_call(^(NSInteger stage) {
        ReportRemoteCallStage(report, stage);
    }, ^(NSString *line) {
        DemoLog(line);
    }, &error);

    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed) {
        DemoLog([NSString stringWithFormat:@"Duo RemoteCall failed: %@",
            error.localizedDescription ?: @"unknown error"]);
    }
    return passed;
}

static BOOL RunDuoLibrary(pid_t targetPID, NSString *processName,
                          NSString *libraryPath, NSInteger threadIndex,
                          void (^report)(DemoPhase))
{
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });
    RCDuoWorkerIO io = {.fd = -1};
    NSError *error = nil;
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
    BOOL passed = NO;
    NSInteger first = threadIndex >= 0 ? threadIndex : 0;
    NSInteger last = threadIndex >= 0 ? threadIndex : 7;
    NSUInteger attempted = 0, skippedBeforeMutation = 0;
    BOOL threadListExhausted = NO;
    for (NSInteger index = first; attached && index <= last; ++index) {
        ++attempted;
        DemoSetStatus([NSString stringWithFormat:
            @"正在检查第 %ld 个线程…", (long)index]);
        passed = krw_duo_remote_dlopen(
            targetPID, processName, libraryPath, (NSUInteger)index,
            ^(NSString *line) { DemoLog(line); }, &error);
        if (passed || krw_duo_worker_io_quarantined()) break;
        NSString *reason = error.localizedDescription ?: @"";
        BOOL missingThread = [reason containsString:@"no thread at index"];
        BOOL preflightRejected = missingThread ||
            [reason containsString:@"already handling"] ||
            [reason containsString:@"pre-existing exception"] ||
            [reason containsString:@"snapshot did not match"];
        if (preflightRejected) {
            ++skippedBeforeMutation;
            DemoLog([NSString stringWithFormat:
                @"Thread %ld skipped before mutation: %@",
                (long)index, reason]);
            error = nil;
            if (missingThread) {
                // Indices are contiguous; a missing index proves every higher
                // index is absent too. Do not issue redundant remote calls.
                threadListExhausted = YES;
                break;
            }
            continue;
        }
        // Once mutation begins, never try another thread after a failure.
        break;
    }
    DemoLog([NSString stringWithFormat:
        @"THREAD_SCAN complete attempted=%lu skipped_before_mutation=%lu list_exhausted=%d",
        (unsigned long)attempted, (unsigned long)skippedBeforeMutation,
        threadListExhausted]);
    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed) {
        NSString *status = error ? DemoChineseMessage(error.localizedDescription) :
            (threadListExhausted || skippedBeforeMutation ?
                @"自动检查的线程中没有可安全使用的线程，请查看日志。" :
                @"远程加载失败，请查看日志。");
        DemoSetStatus(status);
        DemoLog([NSString stringWithFormat:@"Duo dlopen failed: %@",
            error.localizedDescription ?: @"all bounded preflight candidates were skipped"]);
    }
    return passed;
}

void RemoteLibraryRun(pid_t targetPID, NSString *processName,
                      NSString *libraryPath, NSInteger threadIndex,
                      void (^phase)(DemoPhase))
{
    static BOOL libraryRunning = NO;
    void (^report)(DemoPhase) = [phase copy];
    @synchronized (NSObject.class) {
        if (libraryRunning) {
            DemoSetStatus(@"已有加载任务正在运行，请等待它结束。");
            report(DemoPhaseFailed);
            return;
        }
        libraryRunning = YES;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @try {
            NSString *machine = nil, *build = nil;
            RCDemoTarget target = RCDemoCurrentTarget(&machine, &build);
            if (target != RCDemoTargetDuo24A94425) {
                DemoSetStatus([NSString stringWithFormat:
                    @"此研究模式仅适配 Duo：%@ / %@", machine, build]);
                report(DemoPhaseFailed);
                return;
            }
            report(DemoPhaseKASLR);
            DemoSetStatus(@"正在初始化内核读写环境，首次运行需要下载内核缓存…");
            int status = krw_init(^(NSString *line) { DemoLog(line); });
            if (status != KRWStatusOK) {
                NSString *initializationError = krw_last_error();
                int cleanup = krw_deinit();
                if (cleanup != KRWStatusOK) {
                    DemoLog([NSString stringWithFormat:
                        @"KRW cleanup after initialization failure failed: %@",
                        krw_last_error()]);
                }
                DemoSetStatus([NSString stringWithFormat:@"初始化失败：%@",
                    DemoChineseMessage(initializationError)]);
                report(DemoPhaseFailed);
                return;
            }
            report(DemoPhaseRemoteCall);
            if (targetPID > 1) {
                DemoSetStatus([NSString stringWithFormat:
                    @"正在目标进程 PID %d 中加载 dylib…", targetPID]);
            } else {
                DemoSetStatus([NSString stringWithFormat:
                    @"正在按进程名“%@”查找目标并加载 dylib…", processName]);
            }
            BOOL passed = RunDuoLibrary(targetPID, processName, libraryPath,
                                        threadIndex, report);
            if (krw_duo_worker_io_quarantined()) {
                DemoLog(@"KRW cleanup skipped because RemoteCall retained an unsafe worker");
                passed = NO;
            } else {
                int cleanup = krw_deinit();
                if (cleanup != KRWStatusOK) {
                    DemoLog([NSString stringWithFormat:
                        @"KRW cleanup failed: %@", krw_last_error()]);
                    DemoSetStatus(@"dylib 可能已加载，但内核清理失败。请立即重启手机，不要再次尝试。");
                    passed = NO;
                }
            }
            if (passed) {
                DemoSetStatus(@"dylib 已由目标进程加载。若日志出现 reboot_required=1，请重启手机完成清理。");
            } else if (krw_duo_worker_io_quarantined()) {
                DemoSetStatus(@"加载未完成，内核工作线程需要通过重启手机恢复。请勿连续重试。");
            }
            report(passed ? DemoPhaseDone : DemoPhaseFailed);
        } @finally {
            @synchronized (NSObject.class) {
                libraryRunning = NO;
            }
        }
    });
}


static BOOL RunLegacy(KRWInfo info, void (^report)(DemoPhase))
{
    rc_compat_init(info.kernelSlide);

    NSString *error = nil;
    if (!RCBulkSessionBegin(&error)) {
        DemoLog([NSString stringWithFormat:
            @"bulk session begin failed; reboot before retrying: %@", error]);
        return NO;
    }

    int status = rc_run(^(NSInteger stage) {
        ReportRemoteCallStage(report, stage);
    });

    NSString *endError = nil;
    if (!RCBulkSessionEnd(&endError)) {
        DemoLog([NSString stringWithFormat:
            @"bulk session end failed; reboot before retrying: %@", endError]);
        return NO;
    }
    if (status != 0) {
        DemoLog([NSString stringWithFormat:@"RemoteCall failed: %d", status]);
        return NO;
    }
    return YES;
}

void RemoteCallRun(void (^phase)(DemoPhase))
{
    void (^report)(DemoPhase) = [phase copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *machine = nil;
        NSString *build = nil;
        RCDemoTarget target = RCDemoCurrentTarget(&machine, &build);
        if (target == RCDemoTargetUnsupported) {
            DemoSetStatus([NSString stringWithFormat:
                @"此设备的 RemoteCall 未适配：%@ / %@", machine, build]);
            DemoLog([NSString stringWithFormat:@"unsupported target %@/%@",
                machine, build]);
            report(DemoPhaseFailed);
            return;
        }

        if (target == RCDemoTargetLegacy24B156) {
            NSString *error = nil;
            if (!RCBulkSessionAdmit(&error)) {
                DemoSetStatus(@"检测到上次运行未清理，请重启设备后再试。");
                DemoLog(error);
                report(DemoPhaseFailed);
                return;
            }
        }

        report(DemoPhaseKASLR);
        DemoSetStatus(@"正在准备当前设备的内核访问环境…");
        int status = krw_init(^(NSString *line) {
            DemoLog(line);
            if ([line containsString:@"KASLR RESOLVED"] ||
                [line containsString:@"KASLR CACHE HIT"]) {
                report(DemoPhaseExploit);
            }
        });
        if (status != KRWStatusOK) {
            DemoSetStatus(@"初始化失败。请确认设备与系统构建号受支持；重试前请重启设备。");
            DemoLog([NSString stringWithFormat:@"krw_init failed: %@",
                krw_last_error()]);
            report(DemoPhaseFailed);
            return;
        }

        KRWInfo info = krw_info();
        DemoLog([NSString stringWithFormat:@"krw ready slide=%#llx base=%#llx",
            info.kernelSlide, info.kernelBase]);

        BOOL x1RemoteCall = target == RCDemoTargetDuo24A94425 ||
            target == RCDemoTargetX1Phone24A446;
        BOOL passed = x1RemoteCall ? RunDuo(report) :
            RunLegacy(info, report);
        DemoSetStatus(passed ?
            @"SpringBoard 浮层已创建。重启设备即可移除。" :
            @"RemoteCall 未完成。为避免残留状态，请重启设备后再试。");
        report(passed ? DemoPhaseDone : DemoPhaseFailed);
    });
}
