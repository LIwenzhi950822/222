#import <Foundation/Foundation.h>

__attribute__((constructor)) static void CTFProbeLoaded(void) {
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:
        @"Documents/CTFProbe-loaded.txt"];
    NSString *message = [NSString stringWithFormat:
        @"CTFProbe loaded in pid=%d at %@\n", getpid(), NSDate.date];
    [message writeToFile:path atomically:YES encoding:NSUTF8StringEncoding
                   error:nil];
    NSLog(@"[CTFProbe] loaded pid=%d", getpid());
}
