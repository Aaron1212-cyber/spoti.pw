#import "SGCLAlbums.h"
#import "SGCLDownloadManager.h"

NSNotificationName const SGCLAlbumsDidChangeNotification = @"spotifyglass.cloudlocal.albums";
static NSString *const kSGCLAlbumsKey = @"spotifyglass.cloudlocal.albums";
static NSString *const kSGCLAlbumAssignmentsKey = @"spotifyglass.cloudlocal.albumAssignments";

static NSString *SGCLCleanAlbumName(NSString *name) {
    NSString *clean = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (clean.length <= 80) return clean;
    NSRange range = [clean rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 80)];
    return [clean substringWithRange:range];
}

@interface SGCLAlbums ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, SGCLDriveItem *> *pendingItems;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *pendingAlbums;
@end

@implementation SGCLAlbums

+ (instancetype)shared {
    static SGCLAlbums *albums;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ albums = [SGCLAlbums new]; });
    return albums;
}

- (instancetype)init {
    if ((self = [super init])) {
        _pendingItems = [NSMutableDictionary dictionary];
        _pendingAlbums = [NSMutableDictionary dictionary];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(downloadDidChange:)
                                                   name:SGCLDownloadDidChangeNotification object:nil];
    }
    return self;
}

- (NSArray<NSString *> *)storedNames {
    NSArray *saved = [NSUserDefaults.standardUserDefaults arrayForKey:kSGCLAlbumsKey];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (id name in saved) {
        if ([name isKindOfClass:NSString.class] && [name length]) [names addObject:name];
    }
    return names;
}

- (NSDictionary<NSString *, NSString *> *)assignments {
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:kSGCLAlbumAssignmentsKey];
    return [saved isKindOfClass:NSDictionary.class] ? saved : @{};
}

- (NSArray<NSString *> *)albumNames {
    return [[self storedNames] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

- (NSString *)existingAlbumMatching:(NSString *)name {
    for (NSString *storedName in [self storedNames]) {
        if ([storedName caseInsensitiveCompare:name] == NSOrderedSame) return storedName;
    }
    return nil;
}

- (NSString *)createAlbumNamed:(NSString *)name {
    NSString *clean = SGCLCleanAlbumName(name ?: @"");
    if (!clean.length) return nil;
    NSString *existing = [self existingAlbumMatching:clean];
    if (existing) return existing;
    NSMutableArray *names = [[self storedNames] mutableCopy];
    [names addObject:clean];
    [NSUserDefaults.standardUserDefaults setObject:names forKey:kSGCLAlbumsKey];
    [NSNotificationCenter.defaultCenter postNotificationName:SGCLAlbumsDidChangeNotification object:nil];
    return clean;
}

- (void)deleteAlbumNamed:(NSString *)name {
    NSString *existing = [self existingAlbumMatching:name ?: @""];
    if (!existing) return;
    NSMutableArray *names = [[self storedNames] mutableCopy];
    [names removeObject:existing];
    NSMutableDictionary *map = [[self assignments] mutableCopy];
    for (NSString *identifier in map.allKeys) {
        if ([map[identifier] isEqual:existing]) [map removeObjectForKey:identifier];
    }
    [NSUserDefaults.standardUserDefaults setObject:names forKey:kSGCLAlbumsKey];
    [NSUserDefaults.standardUserDefaults setObject:map forKey:kSGCLAlbumAssignmentsKey];
    if (name.length && ![SGCLDownloadManager.shared isAlbumActive:name]) {
        NSError *activationError = [SGCLDownloadManager.shared setAlbum:name active:NO];
        if (activationError) NSLog(@"[CloudLocal] Could not keep inactive album out of Local Files: %@", activationError);
    }
    [NSNotificationCenter.defaultCenter postNotificationName:SGCLAlbumsDidChangeNotification object:nil];
}

- (NSString *)albumForIdentifier:(NSString *)identifier {
    if (!identifier.length) return nil;
    NSString *album = [self assignments][identifier];
    return [album isKindOfClass:NSString.class] ? [self existingAlbumMatching:album] : nil;
}

- (void)assignIdentifier:(NSString *)identifier toAlbum:(NSString *)album {
    if (!identifier.length) return;
    NSMutableDictionary *map = [[self assignments] mutableCopy];
    NSString *name = album.length ? [self createAlbumNamed:album] : nil;
    if (name) map[identifier] = name;
    else [map removeObjectForKey:identifier];
    [NSUserDefaults.standardUserDefaults setObject:map forKey:kSGCLAlbumAssignmentsKey];
    if (name) {
        // A downloaded track can be moved into an album after it already exists on disk.
        // Apply that album's current state immediately instead of leaving it visible by accident.
        NSError *locationError = [SGCLDownloadManager.shared setAlbum:name
            active:[SGCLDownloadManager.shared isAlbumActive:name]];
        if (locationError) NSLog(@"[CloudLocal] Could not sync reassigned track with its album state: %@", locationError);
    }
    [NSNotificationCenter.defaultCenter postNotificationName:SGCLAlbumsDidChangeNotification object:nil];
}

- (void)setPendingAlbum:(NSString *)album forItem:(SGCLDriveItem *)item {
    if (!item.identifier.length) return;
    if (album.length) {
        self.pendingItems[item.identifier] = item;
        self.pendingAlbums[item.identifier] = album;
    } else {
        [self.pendingItems removeObjectForKey:item.identifier];
        [self.pendingAlbums removeObjectForKey:item.identifier];
    }
}

- (NSString *)pendingAlbumForIdentifier:(NSString *)identifier {
    if (!identifier.length) return nil;
    return self.pendingAlbums[identifier];
}

- (void)pruneKeepingIdentifiers:(NSSet<NSString *> *)identifiers {
    NSMutableDictionary *map = [[self assignments] mutableCopy];
    BOOL changed = NO;
    for (NSString *identifier in map.allKeys) {
        if (![identifiers containsObject:identifier]) {
            [map removeObjectForKey:identifier];
            changed = YES;
        }
    }
    if (changed) [NSUserDefaults.standardUserDefaults setObject:map forKey:kSGCLAlbumAssignmentsKey];
}

- (void)downloadDidChange:(NSNotification *)note {
    NSString *identifier = [note.object isKindOfClass:NSString.class] ? note.object : nil;
    SGCLDriveItem *item = identifier ? self.pendingItems[identifier] : nil;
    if (!item) return;
    SGCLDownloadStatus *status = [SGCLDownloadManager.shared statusForItem:item];
    if (status.state == SGCLDownloadDone && [SGCLDownloadManager.shared canRemoveDownloadedItem:item]) {
        NSString *album = self.pendingAlbums[identifier];
        [self.pendingItems removeObjectForKey:identifier];
        [self.pendingAlbums removeObjectForKey:identifier];
        [self assignIdentifier:identifier toAlbum:album];
        // Reconcile the file's physical location with the album's current state. This also covers
        // an activation toggle while the download or FLAC conversion was still in flight.
        NSError *locationError = [SGCLDownloadManager.shared setAlbum:album
            active:[SGCLDownloadManager.shared isAlbumActive:album]];
        if (locationError) NSLog(@"[CloudLocal] Could not place completed track in its album state: %@", locationError);
    } else if (status.state == SGCLDownloadFailed) {
        [self.pendingItems removeObjectForKey:identifier];
        [self.pendingAlbums removeObjectForKey:identifier];
    }
}

@end
