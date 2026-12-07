// LiveCap Hook — 纯 ObjC runtime 版（不依赖 CydiaSubstrate）
//
// 关键：TrollStore 环境没有 Substrate，用 %hook/Logos 编出来的 dylib 会在 dyld 阶段
// 因为找不到 CydiaSubstrate.framework 而静默加载失败（2026-12-07 实测）。
// 所以这里全部用 method_setImplementation，编译成普通 dylib。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma mark - 日志

static NSString *LCFallbackPath(void) {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [dir stringByAppendingPathComponent:@"livecap_hook.log"];
}

static void LCWrite(NSString *line) {
    // 优先公共目录（Filza 直接可见），失败退到 App 沙盒
    NSArray *paths = @[@"/var/mobile/Documents/livecap_hook.log", LCFallbackPath()];
    NSData *data = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    for (NSString *p in paths) {
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:p];
        if (!fh) {
            if ([[NSFileManager defaultManager] createFileAtPath:p contents:nil attributes:nil]) {
                fh = [NSFileHandle fileHandleForWritingAtPath:p];
            }
        }
        if (fh) {
            @try {
                [fh seekToEndOfFile];
                [fh writeData:data];
                [fh closeFile];
                return;
            } @catch (NSException *e) { }
        }
    }
}

static void LC(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"%@ %@", [NSDate date], s];
    NSLog(@"[LCH] %@", line);
    LCWrite(line);
}

#pragma mark - 过滤

static BOOL LCInteresting(NSString *u) {
    if (![u isKindOfClass:[NSString class]] || u.length == 0) return NO;
    NSString *l = u.lowercaseString;
    NSArray *keys = @[@"play", @"room", @"live", @"stream", @"token", @".flv",
                      @"m3u8", @"agora", @"pull", @"channel", @"wssecret"];
    for (NSString *k in keys) {
        if ([l containsString:k]) return YES;
    }
    return NO;
}

static void LCLogURL(NSString *tag, NSString *u) {
    if (!LCInteresting(u)) return;
    LC(@"[%@] %@", tag, u);
}

#pragma mark - hook 工具

static void hookClassSel(const char *cls, const char *sel, NSString *tag) {
    Class c = objc_getClass(cls);
    if (!c) { LC(@"[MISS] class %s", cls); return; }
    SEL s = sel_registerName(sel);
    Method m = class_getClassMethod(c, s);
    if (!m) { LC(@"[MISS] +%s %s", cls, sel); return; }
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^id(id self, id arg) {
        if ([arg isKindOfClass:[NSString class]]) LCLogURL(tag, arg);
        else if ([arg isKindOfClass:[NSURL class]]) LCLogURL(tag, [(NSURL *)arg absoluteString]);
        return ((id (*)(id, SEL, id))orig)(self, s, arg);
    }));
    LC(@"[HOOK] +[%s %s]", cls, sel);
}

static void hookInstSel(const char *cls, const char *sel, NSString *tag) {
    Class c = objc_getClass(cls);
    if (!c) { LC(@"[MISS] class %s", cls); return; }
    SEL s = sel_registerName(sel);
    Method m = class_getInstanceMethod(c, s);
    if (!m) { LC(@"[MISS] -%s %s", cls, sel); return; }
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^id(id self, id arg) {
        if ([arg isKindOfClass:[NSURL class]]) LCLogURL(tag, [(NSURL *)arg absoluteString]);
        else if ([arg isKindOfClass:[NSURLRequest class]]) LCLogURL(tag, [[(NSURLRequest *)arg URL] absoluteString]);
        else if ([arg isKindOfClass:[NSString class]]) LCLogURL(tag, arg);
        return ((id (*)(id, SEL, id))orig)(self, s, arg);
    }));
    LC(@"[HOOK] -[%s %s]", cls, sel);
}

#pragma mark - 加载

__attribute__((constructor)) static void lc_init(void) {
    LC(@"===== HOOK LOADED =====");
    LC(@"bundle=%@", [[NSBundle mainBundle] bundleIdentifier]);

    hookClassSel("NSURL", "URLWithString:", @"NSURL");
    hookInstSel("NSURLSession", "dataTaskWithURL:", @"SESSION");
    hookInstSel("NSURLSession", "dataTaskWithRequest:", @"SESSION");
    hookInstSel("NSURLSession", "downloadTaskWithURL:", @"DL");
    hookInstSel("AVPlayerItem", "initWithURL:", @"AV");

    LC(@"===== HOOK READY =====");

    // 2 秒后弹窗，肉眼确认 dylib 是否真的加载了
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIWindow *keyWin = nil;
        if (@available(iOS 15.0, *)) {
            for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                if (![sc isKindOfClass:[UIWindowScene class]]) continue;
                for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                    if (w.isKeyWindow) { keyWin = w; break; }
                }
                if (keyWin) break;
            }
        }
        if (!keyWin) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            for (UIWindow *w in [UIApplication sharedApplication].windows) {
                if (w.isKeyWindow) { keyWin = w; break; }
            }
#pragma clang diagnostic pop
        }
        if (keyWin && keyWin.rootViewController) {
            UIAlertController *a = [UIAlertController
                alertControllerWithTitle:@"LiveCap Hook"
                                 message:@"dylib 已加载，日志：/var/mobile/Documents/livecap_hook.log"
                          preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [keyWin.rootViewController presentViewController:a animated:YES completion:nil];
        }
    });
}
