#include <math.h>
// Bridge to MediaRemote.
// Since macOS 15.4 MediaRemote gives Now Playing only to system processes.
// /usr/bin/perl is an Apple system binary, so Komori launches perl,
// which loads this library and calls komori_stream().
// Protocol: JSON lines with the state go to stdout, commands come from stdin
// (play, pause, toggle, next, prev, seek <seconds>, shuffle <0|1>).

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdio.h>

typedef void (*GetInfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*GetPlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef void (*GetClientFn)(dispatch_queue_t, void (^)(id));
typedef CFStringRef (*ClientBundleFn)(id);
typedef CFStringRef (*ClientParentBundleFn)(id);
typedef void (*RegisterFn)(dispatch_queue_t);
typedef Boolean (*SendCommandFn)(int, CFDictionaryRef);
typedef void (*SetElapsedFn)(double);
typedef void (*SetShuffleFn)(int);

static GetInfoFn gInfo;
static GetPlayingFn gPlaying;
static GetClientFn gClient;
static ClientBundleFn gClientBundle;
static ClientParentBundleFn gClientParent;
static SendCommandFn gSend;
static SetElapsedFn gSeek;
static SetShuffleFn gShuffle;

static NSString *lastArtworkId = nil;
static NSString *lastLine = nil;
static dispatch_queue_t q;

static void emit(NSDictionary *d) {
  NSData *json = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
  if (!json) return;
  NSString *s = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
  @synchronized([NSProcessInfo processInfo]) {
    fprintf(stdout, "%s\n", s.UTF8String);
    fflush(stdout);
  }
}

static id jsonSafe(id v) {
  if (!v) return [NSNull null];
  // A stream reports its duration as infinity: JSON doesn't accept it and the whole frame was silently lost,
  // so the island kept showing the previous video. A non-finite number is sent as -1 ("live").
  if ([v isKindOfClass:[NSNumber class]]) { double d = [v doubleValue]; return isfinite(d) ? v : @(-1); }
  if ([v isKindOfClass:[NSString class]]) return v;
  if ([v isKindOfClass:[NSDate class]]) return @([(NSDate *)v timeIntervalSince1970]);
  return [v description];
}

static void poll(void) {
  gInfo(q, ^(CFDictionaryRef ref) {
    NSDictionary *info = (__bridge NSDictionary *)ref;
    gPlaying(q, ^(Boolean playing) {
      void (^finish)(NSString *) = ^(NSString *bundle) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        out[@"type"] = @"state";
        out[@"playing"] = @(playing ? YES : NO);
        out[@"bundle"] = jsonSafe(bundle);
        out[@"title"] = jsonSafe(info[@"kMRMediaRemoteNowPlayingInfoTitle"]);
        out[@"artist"] = jsonSafe(info[@"kMRMediaRemoteNowPlayingInfoArtist"]);
        out[@"album"] = jsonSafe(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]);
        out[@"duration"] = jsonSafe(info[@"kMRMediaRemoteNowPlayingInfoDuration"]);
        out[@"elapsed"] = jsonSafe(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]);
        out[@"rate"] = jsonSafe(info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"]);
        out[@"timestamp"] = jsonSafe(info[@"kMRMediaRemoteNowPlayingInfoTimestamp"]);
        out[@"shuffle"] = jsonSafe(info[@"kMRMediaRemoteNowPlayingInfoShuffleMode"]);
        NSString *artId = info[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"];
        NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
        if (!artId && art) artId = [NSString stringWithFormat:@"%lu", (unsigned long)art.hash];
        out[@"artworkId"] = jsonSafe(artId);
        NSString *line = [NSString stringWithFormat:@"%@", out];
        BOOL artChanged = art && artId && ![artId isEqualToString:lastArtworkId ?: @""];
        if (artChanged) {
          out[@"artwork"] = [art base64EncodedStringWithOptions:0];
          lastArtworkId = artId;
        }
        // A frame without an image (Spotify does this on a track change): the app has already shown the placeholder,
        // so the same image has to be sent again when it comes back.
        if (!art) lastArtworkId = nil;
        if (artChanged || ![line isEqualToString:lastLine ?: @""]) {
          lastLine = line;
          emit(out);
        }
      };
      if (gClient && gClientBundle) {
        gClient(q, ^(id client) {
          NSString *bundle = nil;
          if (client) {
            if (gClientParent) bundle = (__bridge NSString *)gClientParent(client);
            if (!bundle) bundle = (__bridge NSString *)gClientBundle(client);
          }
          finish(bundle);
        });
      } else {
        finish(nil);
      }
    });
  });
}

static void handleCommand(NSString *line) {
  NSArray *p = [line componentsSeparatedByString:@" "];
  NSString *cmd = p.firstObject;
  if ([cmd isEqualToString:@"play"]) gSend(0, nil);
  else if ([cmd isEqualToString:@"pause"]) gSend(1, nil);
  else if ([cmd isEqualToString:@"toggle"]) gSend(2, nil);
  else if ([cmd isEqualToString:@"next"]) gSend(4, nil);
  else if ([cmd isEqualToString:@"prev"]) gSend(5, nil);
  else if ([cmd isEqualToString:@"seek"] && p.count > 1 && gSeek) gSeek([p[1] doubleValue]);
  else if ([cmd isEqualToString:@"shuffle"] && p.count > 1 && gShuffle) gShuffle([p[1] intValue] ? 3 : 1);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), q, ^{ poll(); });
}

void komori_stream(void) {
  @autoreleasepool {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!h) { emit(@{@"type": @"error", @"message": @"no MediaRemote"}); return; }
    gInfo = (GetInfoFn)dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    gPlaying = (GetPlayingFn)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    gClient = (GetClientFn)dlsym(h, "MRMediaRemoteGetNowPlayingClient");
    gClientBundle = (ClientBundleFn)dlsym(h, "MRNowPlayingClientGetBundleIdentifier");
    gClientParent = (ClientParentBundleFn)dlsym(h, "MRNowPlayingClientGetParentAppBundleIdentifier");
    gSend = (SendCommandFn)dlsym(h, "MRMediaRemoteSendCommand");
    gSeek = (SetElapsedFn)dlsym(h, "MRMediaRemoteSetElapsedTime");
    gShuffle = (SetShuffleFn)dlsym(h, "MRMediaRemoteSetShuffleMode");
    RegisterFn reg = (RegisterFn)dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications");
    if (!gInfo || !gPlaying || !gSend) { emit(@{@"type": @"error", @"message": @"symbols"}); return; }

    q = dispatch_queue_create("komori.media", DISPATCH_QUEUE_SERIAL);
    if (reg) reg(q);
    NSArray *names = @[
      @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
      @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
      @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
      @"kMRMediaRemoteNowPlayingPlaybackQueueChangedNotification",
    ];
    for (NSString *n in names) {
      [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *note) {
        dispatch_async(q, ^{ poll(); });
      }];
    }
    emit(@{@"type": @"ready"});
    poll();

    // Safety net: poll once a second (some players don't send notifications).
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, 100 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(t, ^{ poll(); });
    dispatch_resume(t);

    // Commands from stdin. stdin closed = Komori quit, so exit.
    [NSThread detachNewThreadWithBlock:^{
      char buf[512];
      while (fgets(buf, sizeof buf, stdin)) {
        NSString *line = [[NSString stringWithUTF8String:buf] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        dispatch_async(q, ^{ handleCommand(line); });
      }
      exit(0);
    }];

    CFRunLoopRun();
  }
}
