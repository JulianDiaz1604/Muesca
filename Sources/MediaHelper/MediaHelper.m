// Lee lo que suena en el sistema (navegadores y cualquier otra app) y lo escribe
// como una linea JSON por cambio en la salida estandar. Recibe ordenes por la entrada.
//
// EXPERIMENTAL: usa MediaRemote, un framework privado. Desde macOS 15.4 solo responde a
// procesos firmados por Apple, por eso esta libreria se carga dentro de /usr/bin/perl.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

static void (*getInfo)(dispatch_queue_t, void (^)(CFDictionaryRef));
static void (*getClient)(dispatch_queue_t, void (^)(id));
static void (*getPlaying)(dispatch_queue_t, void (^)(Boolean));
static void (*registerNotifications)(dispatch_queue_t);
static Boolean (*sendCommand)(unsigned int, CFDictionaryRef);
static void (*setElapsed)(double);
static NSString *(*bundleID)(id);
static NSString *(*parentBundleID)(id);

static NSData *lastLine;
static NSString *lastArtworkKey;

static void emit(NSDictionary *info, id client, BOOL playing) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
    NSString *app = client ? (parentBundleID(client) ?: bundleID(client)) : nil;
    if (title.length && app) {
        out[@"app"] = app;
        out[@"title"] = title;
        out[@"artist"] = info[@"kMRMediaRemoteNowPlayingInfoArtist"] ?: @"";
        out[@"duration"] = info[@"kMRMediaRemoteNowPlayingInfoDuration"] ?: @0;
        out[@"elapsed"] = info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] ?: @0;
        NSDate *stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
        if (stamp) out[@"timestamp"] = @(stamp.timeIntervalSince1970);
        out[@"playing"] = @(playing);

        // La caratula pesa mucho: solo viaja cuando cambia.
        NSData *artwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
        NSString *key = [NSString stringWithFormat:@"%@|%@|%lu|%lu", app, title,
                         (unsigned long)artwork.length, (unsigned long)artwork.hash];
        if (![key isEqualToString:lastArtworkKey]) {
            lastArtworkKey = key;
            out[@"artwork"] = artwork ? [artwork base64EncodedStringWithOptions:0] : @"";
        }
    } else {
        lastArtworkKey = nil;
    }
    for (NSString *number in @[@"duration", @"elapsed"]) {
        if (out[number] && !isfinite([out[number] doubleValue])) out[number] = @0;
    }
    NSData *line = [NSJSONSerialization dataWithJSONObject:out options:NSJSONWritingSortedKeys error:nil];
    if (!line || [line isEqualToData:lastLine]) return;
    lastLine = line;
    fwrite(line.bytes, 1, line.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static void refresh(dispatch_queue_t queue) {
    getInfo(queue, ^(CFDictionaryRef raw) {
        NSDictionary *info = [(__bridge NSDictionary *)raw copy] ?: @{};
        getClient(queue, ^(id client) {
            getPlaying(queue, ^(Boolean playing) { emit(info, client, playing); });
        });
    });
}

__attribute__((visibility("default"))) void muesca_media_run(void) {
    @autoreleasepool {
        void *lib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (!lib) _exit(2);
        getInfo = dlsym(lib, "MRMediaRemoteGetNowPlayingInfo");
        getClient = dlsym(lib, "MRMediaRemoteGetNowPlayingClient");
        getPlaying = dlsym(lib, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
        registerNotifications = dlsym(lib, "MRMediaRemoteRegisterForNowPlayingNotifications");
        sendCommand = dlsym(lib, "MRMediaRemoteSendCommand");
        setElapsed = dlsym(lib, "MRMediaRemoteSetElapsedTime");
        bundleID = dlsym(lib, "MRNowPlayingClientGetBundleIdentifier");
        parentBundleID = dlsym(lib, "MRNowPlayingClientGetParentAppBundleIdentifier");
        if (!getInfo || !getClient || !getPlaying || !registerNotifications || !sendCommand || !setElapsed
            || !bundleID || !parentBundleID) _exit(2);

        dispatch_queue_t queue = dispatch_queue_create("muesca.media", DISPATCH_QUEUE_SERIAL);
        registerNotifications(queue);
        for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                        usingBlock:^(NSNotification *note) { refresh(queue); }];
        }
        refresh(queue);

        // Ordenes: "command N" o "seek S". Si Muesca se cierra, la entrada termina y esto tambien.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            char buffer[64];
            while (fgets(buffer, sizeof buffer, stdin)) {
                unsigned int command;
                double seconds;
                if (sscanf(buffer, "command %u", &command) == 1) sendCommand(command, NULL);
                else if (sscanf(buffer, "seek %lf", &seconds) == 1) setElapsed(seconds);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), queue, ^{ refresh(queue); });
            }
            _exit(0);
        });
        CFRunLoopRun();
    }
}
