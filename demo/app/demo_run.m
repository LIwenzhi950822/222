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
    for (NSInteger index = first; attached && index <= last; ++index) {
        DemoSetStatus([NSString stringWithFormat:
            @"正在检查线程序号 %ld…", (long)index]);
        passed = krw_duo_remote_dlopen(
            targetPID, processName, libraryPath, (NSUInteger)index,
            ^(NSString *line) { DemoLog(line); }, &error);
        if (passed || krw_duo_worker_io_quarantined()) break;
        NSString *reason = error.localizedDescription ?: @"";
        BOOL preflightRejected = [reason containsString:@"no thread at index"] ||
            [reason containsString:@"already handling"] ||
            [reason containsString:@"pre-existing exception"] ||
            [reason containsString:@"snapshot did not match"];
        if (preflightRejected) {
            DemoLog([NSString stringWithFormat:
                @"Thread %ld skipped before mutation: %@",
                (long)index, reason]);
            error = nil;
            continue;
        }
        // A failed mutation can retain the target exception action. Never
        // continue scanning another thread in that state.
        break;
    }
    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed) {
        DemoSetStatus(error.localizedDescription ?: @"远程 dlopen 失败");
        DemoLog([NSString stringWithFormat:@"Duo dlopen failed: %@",
            error.localizedDescription ?: @"unknown error"]);
    }
    return passed;
}

void RemoteLibraryRun(pid_t targetPID, NSString *processName,
                      NSString *libraryPath, NSInteger threadIndex,
                      void (^phase)(DemoPhase))
{
    void (^report)(DemoPhase) = [phase copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *machine = nil, *build = nil;
        RCDemoTarget target = RCDemoCurrentTarget(&machine, &build);
        if (target != RCDemoTargetDuo24A94425) {
            DemoSetStatus([NSString stringWithFormat:
                @"此研究模式仅适配 Duo：%@ / %@", machine, build]);
            report(DemoPhaseFailed);
            return;
        }
        report(DemoPhaseKASLR);
        DemoSetStatus(@"正在初始化 KRW，首次需要下载内核缓存…");
        int status = krw_init(^(NSString *line) { DemoLog(line); });
        if (status != KRWStatusOK) {
            DemoSetStatus([NSString stringWithFormat:@"初始化失败：%@",
                krw_last_error()]);
            report(DemoPhaseFailed);
            return;
        }
        report(DemoPhaseRemoteCall);
        if (targetPID > 1) {
            DemoSetStatus([NSString stringWithFormat:
                @"正在目标 PID %d 中调用 dlopen…", targetPID]);
        } else {
            DemoSetStatus([NSString stringWithFormat:
                @"正在按进程名“%@”查找目标并调用 dlopen…", processName]);
        }
        BOOL passed = RunDuoLibrary(targetPID, processName, libraryPath,
                                    threadIndex, report);
        if (passed) DemoSetStatus(@"dlopen 返回有效句柄，线程已恢复。");
        report(passed ? DemoPhaseDone : DemoPhaseFailed);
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
