#import "SGCLDownloadManager.h"
#import "SGCLConfig.h"
#import "SGCLAlbums.h"
#import "SGCLAudioConverter.h"
#import "spotifyglass-Swift.h"
#import <math.h>
#import <UIKit/UIKit.h>

NSNotificationName const SGCLDownloadDidChangeNotification = @"spotifyglass.cloudlocal.download";
static const int kMaxAttempts = 3;
static NSString *const kSGCLManagedDownloadsKey = @"spotifyglass.cloudlocal.managedDownloads";
static NSString *const kSGCLInactiveAlbumsKey = @"spotifyglass.cloudlocal.inactiveAlbums";
static const NSTimeInterval kSGCLDownloadLifetime = 5.0 * 24.0 * 60.0 * 60.0;

@implementation SGCLDownloadStatus
@end

// What the file is called on disk: Drive's name, with only what a path cannot hold taken out.
static NSString *SGCLSafeName(NSString *name) {
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar c = [name characterAtIndex:i];
        [s appendString:(c == '/' || c == ':' || c == '\\' || c < 32) ? @"_" : [NSString stringWithCharacters:&c length:1]];
    }
    NSString *t = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    while ([t hasPrefix:@"."]) t = [t substringFromIndex:1];
    return t.length ? t : @"Untitled";
}

@interface SGCLDownloadManager () <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableDictionary<NSString *, SGCLDownloadStatus *> *statuses;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, SGCLDriveItem *> *tasks;     // task id -> item
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *attempts;
@end

@implementation SGCLDownloadManager

+ (instancetype)shared {
    static SGCLDownloadManager *m; static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [SGCLDownloadManager new]; });
    return m;
}

- (instancetype)init {
    if ((self = [super init])) {
        _statuses = [NSMutableDictionary dictionary];
        _tasks = [NSMutableDictionary dictionary];
        _attempts = [NSMutableDictionary dictionary];
        _session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration
                                                 delegate:self delegateQueue:NSOperationQueue.mainQueue];
        [self purgeExpiredDownloads];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    }
    return self;
}

+ (NSURL *)destinationDirectory {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    return SGCLDestinationSubpath.length ? [docs URLByAppendingPathComponent:SGCLDestinationSubpath isDirectory:YES] : docs;
}


+ (NSURL *)inactiveDirectory {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *directory = [[support URLByAppendingPathComponent:@"CloudLocal/Inactive" isDirectory:YES] URLByStandardizingPath];
    [NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
    return directory;
}

- (NSURL *)managedURLForEntry:(NSDictionary *)entry inactive:(BOOL)inactive {
    NSString *filename = [entry[@"filename"] isKindOfClass:NSString.class] ? entry[@"filename"] : nil;
    if (!filename.length || ![filename.lastPathComponent isEqualToString:filename]) return nil;
    NSURL *root = inactive ? [SGCLDownloadManager inactiveDirectory] : SGCLDownloadManager.destinationDirectory;
    NSURL *url = [[root URLByAppendingPathComponent:filename] standardizedURL];
    return [url.path hasPrefix:[root.path stringByAppendingString:@"/"]] ? url : nil;
}

- (BOOL)isAlbumActive:(NSString *)album {
    if (!album.length) return YES;
    NSArray *inactive = [NSUserDefaults.standardUserDefaults arrayForKey:kSGCLInactiveAlbumsKey] ?: @[];
    return ![inactive containsObject:album];
}

- (NSError *)setIdentifier:(NSString *)identifier active:(BOOL)active {
    if (!identifier.length) return [NSError errorWithDomain:@"SGCLDownloadError" code:14
        userInfo:@{NSLocalizedDescriptionKey:@"No downloaded track was selected."}];
    NSDictionary *entry = [self managedDownloads][identifier];
    if (!entry) return [NSError errorWithDomain:@"SGCLDownloadError" code:15
        userInfo:@{NSLocalizedDescriptionKey:@"This track is not managed by CloudLocal."}];
    NSURL *activeURL = [self managedURLForEntry:entry inactive:NO];
    NSURL *inactiveURL = [self managedURLForEntry:entry inactive:YES];
    if (!activeURL || !inactiveURL) return [NSError errorWithDomain:@"SGCLDownloadError" code:16
        userInfo:@{NSLocalizedDescriptionKey:@"The managed track path is invalid."}];

    BOOL activeExists = [NSFileManager.defaultManager fileExistsAtPath:activeURL.path];
    BOOL inactiveExists = [NSFileManager.defaultManager fileExistsAtPath:inactiveURL.path];
    if (activeExists && inactiveExists) return [NSError errorWithDomain:@"SGCLDownloadError" code:12
        userInfo:@{NSLocalizedDescriptionKey:@"Both active and inactive copies exist for this track. Nothing was moved."}];
    NSURL *source = active ? inactiveURL : activeURL;
    NSURL *destination = active ? activeURL : inactiveURL;
    BOOL sourceExists = active ? inactiveExists : activeExists;
    BOOL destinationExists = active ? activeExists : inactiveExists;
    if (!sourceExists && destinationExists) return nil;
    if (!sourceExists) return nil;

    NSError *directoryError = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:destination.URLByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:&directoryError]) {
        return directoryError ?: [NSError errorWithDomain:@"SGCLDownloadError" code:13
            userInfo:@{NSLocalizedDescriptionKey:@"Could not prepare the track storage directory."}];
    }
    NSError *moveError = nil;
    if (![NSFileManager.defaultManager moveItemAtURL:source toURL:destination error:&moveError]) return moveError;
    [NSNotificationCenter.defaultCenter postNotificationName:SGCLDownloadDidChangeNotification object:identifier];
    return nil;
}

- (NSError *)setAlbum:(NSString *)album active:(BOOL)active {
    if (!album.length) return [NSError errorWithDomain:@"SGCLDownloadError" code:10 userInfo:@{NSLocalizedDescriptionKey:@"No album was selected."}];

    NSMutableArray *inactiveAlbums = [[NSUserDefaults.standardUserDefaults arrayForKey:kSGCLInactiveAlbumsKey] mutableCopy] ?: [NSMutableArray array];
    if (active) [inactiveAlbums removeObject:album];
    else if (![inactiveAlbums containsObject:album]) [inactiveAlbums addObject:album];

    NSURL *activeRoot = SGCLDownloadManager.destinationDirectory;
    NSURL *inactiveRoot = [SGCLDownloadManager inactiveDirectory];
    NSURL *destinationRoot = active ? activeRoot : inactiveRoot;
    NSMutableDictionary *managed = [self managedDownloads];
    NSMutableArray<NSDictionary *> *moves = [NSMutableArray array];

    // Preflight every track before moving anything. A collision therefore cannot leave half an album
    // switched and half still visible in Spotify Local Files.
    for (NSString *identifier in managed.allKeys) {
        if (![[SGCLAlbums.shared albumForIdentifier:identifier] isEqualToString:album]) continue;
        NSDictionary *entry = managed[identifier];
        NSURL *activeURL = [self managedURLForEntry:entry inactive:NO];
        NSURL *inactiveURL = [self managedURLForEntry:entry inactive:YES];
        if (!activeURL || !inactiveURL) continue;

        BOOL activeExists = [NSFileManager.defaultManager fileExistsAtPath:activeURL.path];
        BOOL inactiveExists = [NSFileManager.defaultManager fileExistsAtPath:inactiveURL.path];
        if (activeExists && inactiveExists) {
            return [NSError errorWithDomain:@"SGCLDownloadError" code:12
                userInfo:@{NSLocalizedDescriptionKey:@"Both active and inactive copies exist for a track. Nothing was moved; resolve the duplicate before switching this album."}];
        }

        NSURL *source = active ? inactiveURL : activeURL;
        NSURL *destination = active ? activeURL : inactiveURL;
        BOOL sourceExists = active ? inactiveExists : activeExists;
        BOOL destinationExists = active ? activeExists : inactiveExists;
        if (!sourceExists && destinationExists) continue; // already in the requested state
        if (!sourceExists) continue; // the managed file is missing; never invent or overwrite it
        [moves addObject:@{@"source":source, @"destination":destination}];
    }

    if (moves.count) {
        NSError *directoryError = nil;
        if (![NSFileManager.defaultManager createDirectoryAtURL:destinationRoot
            withIntermediateDirectories:YES attributes:nil error:&directoryError]) {
            return directoryError ?: [NSError errorWithDomain:@"SGCLDownloadError" code:13
                userInfo:@{NSLocalizedDescriptionKey:@"Could not prepare the album storage directory."}];
        }
    }

    NSMutableArray<NSDictionary *> *completed = [NSMutableArray array];
    for (NSDictionary *move in moves) {
        NSURL *source = move[@"source"];
        NSURL *destination = move[@"destination"];
        NSError *moveError = nil;
        if (![NSFileManager.defaultManager moveItemAtURL:source toURL:destination error:&moveError]) {
            NSMutableArray<NSString *> *rollbackFailures = [NSMutableArray array];
            for (NSDictionary *done in completed.reverseObjectEnumerator) {
                NSURL *doneSource = done[@"source"];
                NSURL *doneDestination = done[@"destination"];
                NSError *rollbackError = nil;
                if ([NSFileManager.defaultManager fileExistsAtPath:doneDestination.path] &&
                    ![NSFileManager.defaultManager fileExistsAtPath:doneSource.path] &&
                    ![NSFileManager.defaultManager moveItemAtURL:doneDestination toURL:doneSource error:&rollbackError]) {
                    [rollbackFailures addObject:rollbackError.localizedDescription ?: doneSource.lastPathComponent];
                }
            }
            NSString *message = moveError.localizedDescription ?: @"Could not change album availability.";
            if (rollbackFailures.count) {
                message = [message stringByAppendingFormat:@" Rollback was incomplete: %@",
                    [rollbackFailures componentsJoinedByString:@"; "]];
            }
            return [NSError errorWithDomain:@"SGCLDownloadError" code:11
                userInfo:@{NSLocalizedDescriptionKey:message}];
        }
        [completed addObject:move];
    }

    // Persist the album state only after every move succeeds.
    [NSUserDefaults.standardUserDefaults setObject:inactiveAlbums forKey:kSGCLInactiveAlbumsKey];
    [NSUserDefaults.standardUserDefaults setObject:managed forKey:kSGCLManagedDownloadsKey];
    [NSNotificationCenter.defaultCenter postNotificationName:SGCLDownloadDidChangeNotification object:nil];
    return nil;
}

- (void)applicationDidBecomeActive:(NSNotification *)note {
    [self purgeExpiredDownloads];
}

- (NSMutableDictionary<NSString *, NSDictionary *> *)managedDownloads {
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:kSGCLManagedDownloadsKey];
    return saved ? [saved mutableCopy] : [NSMutableDictionary dictionary];
}

- (NSURL *)downloadDirectoryForItem:(SGCLDriveItem *)item {
    // A track may already belong to an album (for example, after its local copy was removed).
    // Pending assignment takes precedence while a new download is being added to an album.
    NSString *album = [SGCLAlbums.shared pendingAlbumForIdentifier:item.identifier];
    if (!album.length) album = [SGCLAlbums.shared albumForIdentifier:item.identifier];
    return album.length && ![self isAlbumActive:album]
        ? [SGCLDownloadManager inactiveDirectory]
        : [SGCLDownloadManager destinationDirectory];
}

- (BOOL)canRemoveDownloadedItem:(SGCLDriveItem *)item {
    return self.managedDownloads[item.identifier] != nil;
}

- (NSArray<SGCLDriveItem *> *)downloadedItems {
    [self purgeExpiredDownloads];
    NSMutableArray<SGCLDriveItem *> *items = [NSMutableArray array];
    NSDictionary *managed = self.managedDownloads;
    for (NSString *identifier in managed) {
        NSDictionary *entry = managed[identifier];
        NSString *filename = entry[@"filename"];
        if (!filename.length) continue;
        NSURL *fileURL = [self managedURLForEntry:entry inactive:NO];
        NSURL *inactiveURL = [self managedURLForEntry:entry inactive:YES];
        if (!fileURL || !inactiveURL) continue;
        if (![NSFileManager.defaultManager fileExistsAtPath:fileURL.path]) fileURL = inactiveURL;
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:fileURL.path error:nil];
        if (!attributes) continue;

        SGCLDriveItem *item = [SGCLDriveItem new];
        item.identifier = identifier;
        item.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : filename;
        item.mimeType = [entry[@"mimeType"] isKindOfClass:NSString.class] ? entry[@"mimeType"] :
            ([filename.pathExtension.lowercaseString isEqualToString:@"mp3"] ? @"audio/mpeg" : @"audio/*");
        item.size = [attributes[NSFileSize] longLongValue];
        NSTimeInterval downloadedAt = [entry[@"downloadedAt"] doubleValue];
        item.modified = downloadedAt > 0 ? [NSDate dateWithTimeIntervalSince1970:downloadedAt] : nil;
        [items addObject:item];
    }
    return [items sortedArrayUsingComparator:^NSComparisonResult(SGCLDriveItem *a, SGCLDriveItem *b) {
        return [a.name compare:b.name options:NSCaseInsensitiveSearch | NSNumericSearch];
    }];
}

- (void)purgeExpiredDownloads {
    NSMutableDictionary *managed = [self managedDownloads];
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    BOOL changed = NO;
    for (NSString *identifier in managed.allKeys) {
        NSDictionary *entry = managed[identifier];
        NSString *filename = entry[@"filename"];
        NSTimeInterval downloadedAt = [entry[@"downloadedAt"] doubleValue];
        if (!filename.length || downloadedAt <= 0 || now - downloadedAt < kSGCLDownloadLifetime) continue;
        NSURL *fileURL = [self managedURLForEntry:entry inactive:NO];
        NSURL *inactiveURL = [self managedURLForEntry:entry inactive:YES];
        if (fileURL && [NSFileManager.defaultManager fileExistsAtPath:fileURL.path]) [NSFileManager.defaultManager removeItemAtURL:fileURL error:nil];
        if (inactiveURL && [NSFileManager.defaultManager fileExistsAtPath:inactiveURL.path]) [NSFileManager.defaultManager removeItemAtURL:inactiveURL error:nil];
        [managed removeObjectForKey:identifier];
        [self.statuses removeObjectForKey:identifier];
        changed = YES;
    }
    if (changed) [NSUserDefaults.standardUserDefaults setObject:managed forKey:kSGCLManagedDownloadsKey];
}

- (void)removeDownloadedItem:(SGCLDriveItem *)item completion:(void (^)(NSError *))completion {
    NSMutableDictionary *managed = [self managedDownloads];
    NSDictionary *entry = managed[item.identifier];
    if (!entry) {
        NSError *error = [NSError errorWithDomain:@"SGCLDownloadError" code:1 userInfo:@{NSLocalizedDescriptionKey:@"This file was not downloaded by CloudLocal, so it was left untouched."}];
        if (completion) completion(error);
        return;
    }
    NSURL *fileURL = [self managedURLForEntry:entry inactive:NO];
    NSURL *inactiveURL = [self managedURLForEntry:entry inactive:YES];
    NSError *error = nil;
    if (fileURL && [NSFileManager.defaultManager fileExistsAtPath:fileURL.path]) [NSFileManager.defaultManager removeItemAtURL:fileURL error:&error];
    if (!error && inactiveURL && [NSFileManager.defaultManager fileExistsAtPath:inactiveURL.path]) [NSFileManager.defaultManager removeItemAtURL:inactiveURL error:&error];
    if (!error) {
        [managed removeObjectForKey:item.identifier];
        [NSUserDefaults.standardUserDefaults setObject:managed forKey:kSGCLManagedDownloadsKey];
        [self.statuses removeObjectForKey:item.identifier];
        [NSNotificationCenter.defaultCenter postNotificationName:SGCLDownloadDidChangeNotification object:item.identifier];
    }
    if (completion) completion(error);
}

- (SGCLDownloadStatus *)statusForItem:(SGCLDriveItem *)item {
    [self purgeExpiredDownloads];
    SGCLDownloadStatus *s = self.statuses[item.identifier];
    if (s) return s;
    s = [SGCLDownloadStatus new];
    NSDictionary *managedEntry = self.managedDownloads[item.identifier];
    NSString *managedFilename = managedEntry[@"filename"];
    BOOL inactiveOnly = NO;
    BOOL exists = NO;
    if (managedFilename.length) {
        NSURL *activeURL = [self managedURLForEntry:managedEntry inactive:NO];
        NSURL *inactiveURL = [self managedURLForEntry:managedEntry inactive:YES];
        BOOL activeExists = activeURL && [NSFileManager.defaultManager fileExistsAtPath:activeURL.path];
        BOOL inactiveExists = inactiveURL && [NSFileManager.defaultManager fileExistsAtPath:inactiveURL.path];
        exists = activeExists || inactiveExists;
        inactiveOnly = inactiveExists && !activeExists;
    }
    if (!exists) {
        exists = [NSFileManager.defaultManager fileExistsAtPath:
            [[SGCLDownloadManager.destinationDirectory URLByAppendingPathComponent:SGCLSafeName(item.name)] path]];
    }
    s.state = exists ? SGCLDownloadDone : SGCLDownloadIdle;
    s.message = !exists ? nil : (inactiveOnly ? @"Downloaded in CloudLocal · inactive album" : @"Available in Spotify Local Files");
    return s;
}

- (void)setState:(SGCLDownloadState)state progress:(double)p message:(NSString *)msg item:(SGCLDriveItem *)item {
    SGCLDownloadStatus *s = [SGCLDownloadStatus new];
    s.state = state; s.progress = p; s.message = msg;
    self.statuses[item.identifier] = s;
    [NSNotificationCenter.defaultCenter postNotificationName:SGCLDownloadDidChangeNotification object:item.identifier];
}

- (void)retry:(SGCLDriveItem *)item {
    [self.statuses removeObjectForKey:item.identifier];
    [self download:item];
}

- (void)download:(SGCLDriveItem *)item {
    SGCLDownloadStatus *current = [self statusForItem:item];
    if (current.state == SGCLDownloadRunning || current.state == SGCLDownloadDone) return;   // no duplicates
    self.attempts[item.identifier] = @0;
    [self startAttempt:item];
}

- (void)startAttempt:(SGCLDriveItem *)item {
    self.attempts[item.identifier] = @(self.attempts[item.identifier].intValue + 1);
    [SGCLDownloadLogger logWithEvent:@"download_started" provider:([item isKindOfClass:SGCLFilenItem.class] ? @"Filen" : @"Drive")
        itemID:item.identifier filename:item.name attempt:self.attempts[item.identifier].intValue
        chunk:0 chunkCount:([item isKindOfClass:SGCLFilenItem.class] ? ((SGCLFilenItem *)item).chunks : 0)
        host:nil httpStatus:0 bytes:0 message:nil];
    [self setState:SGCLDownloadRunning progress:0 message:nil item:item];
    if ([item isKindOfClass:SGCLFilenItem.class]) {
        [[SGCLFilenClient shared] download:(SGCLFilenItem *)item completion:^(NSURL *location, NSError *error) {
            if (error || !location) {
                [SGCLDownloadLogger log:@"download_failed" provider:@"Filen" itemID:item.identifier filename:item.name
                    attempt:self.attempts[item.identifier].intValue chunk:0 chunkCount:((SGCLFilenItem *)item).chunks
                    host:nil httpStatus:error.code bytes:0 message:error.localizedDescription ?: @"Filen download failed."];
                [self failOrRetry:item message:error.localizedDescription ?: @"Filen download failed." retryable:(error.code == 408 || error.code == 429 || error.code >= 500)];
                return;
            }
            NSURL *destDir = [self downloadDirectoryForItem:item];
            NSError *directoryError = nil;
            if (![NSFileManager.defaultManager createDirectoryAtURL:destDir withIntermediateDirectories:YES attributes:nil error:&directoryError]) {
                [NSFileManager.defaultManager removeItemAtURL:location error:nil];
                [self setState:SGCLDownloadFailed progress:0 message:directoryError.localizedDescription ?: @"Could not create CloudLocal storage directory." item:item];
                return;
            }
            BOOL isFilenFLAC = [item.name.pathExtension.lowercaseString isEqualToString:@"flac"] || [item.mimeType.lowercaseString containsString:@"flac"];
            if (isFilenFLAC) {
                NSString *baseName = [SGCLSafeName(item.name) stringByDeletingPathExtension];
                NSURL *destination = [destDir URLByAppendingPathComponent:[baseName stringByAppendingPathExtension:@"mp3"]];
                if ([NSFileManager.defaultManager fileExistsAtPath:destination.path]) {
                    [NSFileManager.defaultManager removeItemAtURL:location error:nil];
                    [self setState:SGCLDownloadFailed progress:0 message:@"An MP3 with this name already exists. Nothing was overwritten." item:item];
                    return;
                }
                NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
                NSURL *conversionDir = [cache URLByAppendingPathComponent:@"CloudLocalConversion" isDirectory:YES];
                NSError *stageError = nil;
                [NSFileManager.defaultManager createDirectoryAtURL:conversionDir withIntermediateDirectories:YES attributes:nil error:&stageError];
                NSURL *source = [conversionDir URLByAppendingPathComponent:[[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"flac"]];
                if (!stageError) [NSFileManager.defaultManager moveItemAtURL:location toURL:source error:&stageError];
                if (stageError) {
                    [NSFileManager.defaultManager removeItemAtURL:location error:nil];
                    [self setState:SGCLDownloadFailed progress:0 message:stageError.localizedDescription item:item];
                    return;
                }
                [self setState:SGCLDownloadRunning progress:-1 message:@"Converting Filen FLAC to MP3…" item:item];
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    NSError *conversionError = nil;
                    BOOL converted = SGCLConvertFLACToMP3(source, destination, &conversionError);
                    [NSFileManager.defaultManager removeItemAtURL:source error:nil];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (!converted) {
                            [self setState:SGCLDownloadFailed progress:0 message:conversionError.localizedDescription ?: @"FLAC to MP3 conversion failed." item:item];
                            return;
                        }
                        NSMutableDictionary *managed = [self managedDownloads];
                        managed[item.identifier] = @{
                            @"filename":destination.lastPathComponent,
                            @"name":destination.lastPathComponent,
                            @"mimeType":@"audio/mpeg",
                            @"downloadedAt":@(NSDate.date.timeIntervalSince1970)
                        };
                        [NSUserDefaults.standardUserDefaults setObject:managed forKey:kSGCLManagedDownloadsKey];
                        [self setState:SGCLDownloadDone progress:1 message:@"Converted to MP3 and saved to Local Files." item:item];
                    });
                });
                return;
            }
            NSString *filename = SGCLSafeName(item.name);
            NSURL *destination = [destDir URLByAppendingPathComponent:filename];
            if ([NSFileManager.defaultManager fileExistsAtPath:destination.path]) {
                [NSFileManager.defaultManager removeItemAtURL:location error:nil];
                [self setState:SGCLDownloadFailed progress:0 message:@"A file with this name already exists. Nothing was overwritten." item:item];
                return;
            }
            NSError *moveError = nil;
            if (![NSFileManager.defaultManager moveItemAtURL:location toURL:destination error:&moveError]) {
                [NSFileManager.defaultManager removeItemAtURL:location error:nil];
                [self setState:SGCLDownloadFailed progress:0 message:moveError.localizedDescription ?: @"Could not save decrypted Filen audio." item:item];
                return;
            }
            NSMutableDictionary *managed = [self managedDownloads];
            managed[item.identifier] = @{
                @"filename":destination.lastPathComponent,
                @"name":destination.lastPathComponent,
                @"mimeType":item.mimeType ?: @"audio/*",
                @"downloadedAt":@(NSDate.date.timeIntervalSince1970)
            };
            [NSUserDefaults.standardUserDefaults setObject:managed forKey:kSGCLManagedDownloadsKey];
            [SGCLDownloadLogger log:@"download_saved" provider:@"Filen" itemID:item.identifier filename:destination.lastPathComponent
                attempt:self.attempts[item.identifier].intValue chunk:((SGCLFilenItem *)item).chunks
                chunkCount:((SGCLFilenItem *)item).chunks host:nil httpStatus:200 bytes:item.size message:destination.path];
            [self setState:SGCLDownloadDone progress:1 message:@"Downloaded and decrypted from Filen." item:item];
        }];
        return;
    }
    NSURLComponents *c = [NSURLComponents componentsWithString:
        [@"https://www.googleapis.com/drive/v3/files/" stringByAppendingString:(item.targetIdentifier.length ? item.targetIdentifier : item.identifier)]];
    c.queryItems = @[[NSURLQueryItem queryItemWithName:@"alt" value:@"media"], [NSURLQueryItem queryItemWithName:@"supportsAllDrives" value:@"true"]];
    [SGCLDriveClient.shared authorizedRequestForURL:c.URL completion:^(NSMutableURLRequest *req, NSError *error) {
        if (error) { [self setState:SGCLDownloadFailed progress:0 message:error.localizedDescription item:item]; return; }
        NSURLSessionDownloadTask *task = [self.session downloadTaskWithRequest:req];   // streams to a temp file on disk
        self.tasks[@(task.taskIdentifier)] = item;
        [task resume];
    }];
}

- (void)failOrRetry:(SGCLDriveItem *)item message:(NSString *)msg retryable:(BOOL)retryable {
    if (retryable && self.attempts[item.identifier].intValue < kMaxAttempts) {
        NSTimeInterval delay = pow(2, self.attempts[item.identifier].intValue);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self startAttempt:item]; });
    } else {
        [self setState:SGCLDownloadFailed progress:0 message:msg item:item];
    }
}

#pragma mark NSURLSessionDownloadDelegate (main queue)

- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)task
                                      didWriteData:(int64_t)written
                                 totalBytesWritten:(int64_t)totalWritten
                         totalBytesExpectedToWrite:(int64_t)expected {
    SGCLDriveItem *item = self.tasks[@(task.taskIdentifier)];
    if (!item) return;
    double p = expected > 0 ? (double)totalWritten / (double)expected : -1;
    [self setState:SGCLDownloadRunning progress:p message:nil item:item];
}

- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)task
                              didFinishDownloadingToURL:(NSURL *)location {
    SGCLDriveItem *item = self.tasks[@(task.taskIdentifier)];
    if (!item) {
        [NSFileManager.defaultManager removeItemAtURL:location error:nil];
        return;
    }

    // A download task can complete successfully at the transport layer while Google returns
    // an HTTP error document. Never move that response into Spotify's Local Files directory.
    NSHTTPURLResponse *http = [task.response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)task.response : nil;
    NSInteger status = http.statusCode;
    if (!http || status < 200 || status >= 300) {
        NSString *body = [NSString stringWithContentsOfURL:location encoding:NSUTF8StringEncoding error:nil];
        if (body.length > 500) body = [[body substringToIndex:500] stringByAppendingString:@"…"];
        [NSFileManager.defaultManager removeItemAtURL:location error:nil];

        if (status == 401) {
            // The access token may have expired between listing and downloading. The next
            // authorizedRequest refreshes it from the Keychain before retrying.
            [SGCLDriveClient.shared invalidateAccessToken];
        }
        BOOL retryable = (status == 401 || status == 408 || status == 429 || status >= 500);
        NSString *message = http
            ? [NSString stringWithFormat:@"Google Drive HTTP %ld: %@", (long)status, body.length ? body : @"Request failed"]
            : @"Google Drive returned a non-HTTP download response";
        [self failOrRetry:item message:message retryable:retryable];
        return;
    }

    // If the pending album is inactive, keep the completed download out of Spotify's Documents tree.
    NSURL *destDir = [self downloadDirectoryForItem:item];
    NSError *directoryError = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:destDir withIntermediateDirectories:YES attributes:nil error:&directoryError]) {
        [NSFileManager.defaultManager removeItemAtURL:location error:nil];
        [self failOrRetry:item message:directoryError.localizedDescription ?: @"Could not create Spotify Documents directory" retryable:NO];
        return;
    }

    NSString *sourceExtension = item.name.pathExtension.lowercaseString;
    BOOL isFLAC = [sourceExtension isEqualToString:@"flac"] || [item.mimeType.lowercaseString containsString:@"flac"] || [item.targetMimeType.lowercaseString containsString:@"flac"];
    if (isFLAC) {
        NSString *baseName = [SGCLSafeName(item.name) stringByDeletingPathExtension];
        NSURL *dest = [destDir URLByAppendingPathComponent:[baseName stringByAppendingPathExtension:@"mp3"]];
        if ([NSFileManager.defaultManager fileExistsAtPath:dest.path]) {
            [NSFileManager.defaultManager removeItemAtURL:location error:nil];
            [self setState:SGCLDownloadFailed progress:0 message:@"An MP3 with this name already exists in Local Files." item:item];
            return;
        }
        NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
        NSURL *conversionDir = [cache URLByAppendingPathComponent:@"CloudLocalConversion" isDirectory:YES];
        NSError *stageError = nil;
        [NSFileManager.defaultManager createDirectoryAtURL:conversionDir withIntermediateDirectories:YES attributes:nil error:&stageError];
        NSURL *source = [conversionDir URLByAppendingPathComponent:[[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"flac"]];
        if (!stageError) [NSFileManager.defaultManager moveItemAtURL:location toURL:source error:&stageError];
        if (stageError) {
            [NSFileManager.defaultManager removeItemAtURL:location error:nil];
            [self setState:SGCLDownloadFailed progress:0 message:stageError.localizedDescription item:item];
            return;
        }
        [self setState:SGCLDownloadRunning progress:-1 message:@"Converting FLAC to MP3…" item:item];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *conversionError = nil;
            BOOL converted = SGCLConvertFLACToMP3(source, dest, &conversionError);
            [NSFileManager.defaultManager removeItemAtURL:source error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!converted) {
                    [self setState:SGCLDownloadFailed progress:0 message:conversionError.localizedDescription ?: @"FLAC to MP3 conversion failed." item:item];
                    return;
                }
                NSMutableDictionary *managed = [self managedDownloads];
                managed[item.identifier] = @{
                    @"filename": dest.lastPathComponent,
                    @"name": dest.lastPathComponent,
                    @"mimeType": @"audio/mpeg",
                    @"downloadedAt": @(NSDate.date.timeIntervalSince1970)
                };
                [NSUserDefaults.standardUserDefaults setObject:managed forKey:kSGCLManagedDownloadsKey];
                [self setState:SGCLDownloadDone progress:1 message:@"Converted to MP3 and saved to Local Files." item:item];
            });
        });
        return;
    }

    NSURL *dest = [destDir URLByAppendingPathComponent:SGCLSafeName(item.name)];
    NSError *moveError = nil;
    if (![NSFileManager.defaultManager moveItemAtURL:location toURL:dest error:&moveError]) {
        [self failOrRetry:item message:moveError.localizedDescription ?: @"Could not move downloaded file into Spotify Documents" retryable:YES];
        return;
    }
    NSMutableDictionary *managed = [self managedDownloads];
    managed[item.identifier] = @{
        @"filename": dest.lastPathComponent,
        @"name": dest.lastPathComponent,
        @"mimeType": item.mimeType ?: @"audio/*",
        @"downloadedAt": @(NSDate.date.timeIntervalSince1970)
    };
    [NSUserDefaults.standardUserDefaults setObject:managed forKey:kSGCLManagedDownloadsKey];
    [self setState:SGCLDownloadDone progress:1 message:nil item:item];
}

- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    SGCLDriveItem *item = self.tasks[@(task.taskIdentifier)];
    [self.tasks removeObjectForKey:@(task.taskIdentifier)];
    if (!item || !error) return;
    // NSURLErrorCancelled is user-initiated; treat as terminal.
    BOOL retryable = error.code != NSURLErrorCancelled;
    [self failOrRetry:item message:error.localizedDescription retryable:retryable];
}

@end
