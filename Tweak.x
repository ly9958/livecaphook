// LiveCap Hook — 抓签发接口（原生 App）+ Agora 频道参数
//
// 目标：
//   1) 糖心（原生）→ 记录 NSURLSession 的请求/响应，找出「房间号 → play_url」的签发接口
//   2) 蜜语（原生 + Agora）→ 记录 AgoraRtcEngineKit 的 appId / channel / token / uid
//   3) 多彩（Flutter）→ 用不到网络层，但留了播放器 hook 兜底
//
// 日志：写到 App 沙盒的 Documents/livecap_hook.log，同时 NSLog 一份（idevicesyslog 可实时看）

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static NSString *LCLogPath(void) {
    static NSString *p = nil;
    if (!p) {
        NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        p = [dir stringByAppendingPathComponent:@"livecap_hook.log"];
    }
    return p;
}

static void LC(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], s];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:LCLogPath()];
    if (!fh) {
        [[NSFileManager defaultManager] createFileAtPath:LCLogPath() contents:nil attributes:nil];
        fh = [NSFileHandle fileHandleForWritingAtPath:LCLogPath()];
    }
    [fh seekToEndOfFile];
    [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [fh closeFile];

    NSLog(@"[LCH] %@", s);
}

// 只看可能跟「流地址/房间/鉴权」有关的 URL，避免日志被图片、埋点刷爆
static BOOL LCInteresting(NSString *u) {
    if (u.length == 0) return NO;
    NSString *l = u.lowercaseString;
    NSArray *keys = @[@"play", @"room", @"live", @"stream", @"token", @".flv",
                      @"m3u8", @"agora", @"pull", @"channel", @"media"];
    for (NSString *k in keys) {
        if ([l containsString:k]) return YES;
    }
    return NO;
}

static BOOL LCIsMediaURL(NSString *u) {
    NSString *l = u.lowercaseString;
    return [l containsString:@".flv"] || [l containsString:@".m3u8"] ||
           [l containsString:@"rtmp"] || [l containsString:@"wssecret"];
}

static void LCLogRequest(NSURLRequest *r) {
    NSString *u = r.URL.absoluteString;
    if (!LCInteresting(u)) return;
    LC(@"[REQ] %@ %@", r.HTTPMethod ?: @"GET", u);
    if (r.allHTTPHeaderFields.count > 0) {
        LC(@"[HDR] %@", r.allHTTPHeaderFields);
    }
    NSData *body = r.HTTPBody;
    if (body.length > 0) {
        NSString *b = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        if (b) LC(@"[BODY] %@", b.length > 2000 ? [b substringToIndex:2000] : b);
    }
}

static void LCLogResponse(NSURL *url, NSData *data) {
    if (!data || data.length == 0) return;
    NSString *u = url.absoluteString;
    if (!LCInteresting(u) && !LCIsMediaURL(u)) return;
    NSString *b = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!b) return;
    LC(@"[RESP] %@ -> %@", u, b.length > 4000 ? [b substringToIndex:4000] : b);
}

#pragma mark - NSURLSession

%hook NSURLSession

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler {
    LCLogRequest(request);
    if (handler) {
        void (^wrapped)(NSData *, NSURLResponse *, NSError *) =
            ^(NSData *d, NSURLResponse *r, NSError *e) {
                LCLogResponse(request.URL, d);
                handler(d, r, e);
            };
        return %orig(request, wrapped);
    }
    return %orig;
}

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler {
    if (LCInteresting(url.absoluteString)) LC(@"[REQ] GET %@", url.absoluteString);
    if (handler) {
        void (^wrapped)(NSData *, NSURLResponse *, NSError *) =
            ^(NSData *d, NSURLResponse *r, NSError *e) {
                LCLogResponse(url, d);
                handler(d, r, e);
            };
        return %orig(url, wrapped);
    }
    return %orig;
}

%end

#pragma mark - NSURLConnection（老库走这个）

%hook NSURLConnection

+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                 returningResponse:(NSURLResponse **)response
                             error:(NSError **)error {
    LCLogRequest(request);
    NSData *d = %orig;
    LCLogResponse(request.URL, d);
    return d;
}

%end

#pragma mark - Agora（蜜语：拿 appId / channel / token / uid）

%hook AgoraRtcEngineKit

+ (instancetype)sharedEngineWithAppId:(NSString *)appId delegate:(id)delegate {
    LC(@"[AGORA] appId=%@", appId);
    return %orig;
}

- (int)joinChannelByToken:(NSString *)token
                channelId:(NSString *)channelId
                      uid:(NSUInteger)uid
              joinSuccess:(void (^)(NSString *, NSUInteger, NSInteger))success {
    LC(@"[AGORA] join token=%@ channel=%@ uid=%lu", token, channelId, (unsigned long)uid);
    return %orig;
}

- (int)joinChannelByToken:(NSString *)token
                channelId:(NSString *)channelId
                     info:(id)options
                      uid:(NSUInteger)uid
              joinSuccess:(void (^)(NSString *, NSUInteger, NSInteger))success {
    LC(@"[AGORA] join(token/info) token=%@ channel=%@ uid=%lu",
       token, channelId, (unsigned long)uid);
    return %orig;
}

%end

#pragma mark - 播放器兜底（多彩这类 Flutter，网络层 hook 不到，但播放器是原生）

%hook TXVodPlayer
- (int)startPlay:(NSString *)url {
    LC(@"[TXVod] startPlay %@", url);
    return %orig;
}
%end

%hook TXLivePlayer
- (int)startPlay:(NSString *)url {
    LC(@"[TXLive] startPlay %@", url);
    return %orig;
}
%end

%hook AVPlayerItem
- (instancetype)initWithURL:(NSURL *)URL {
    if (LCIsMediaURL(URL.absoluteString)) LC(@"[AVItem] %@", URL.absoluteString);
    return %orig;
}
%end
