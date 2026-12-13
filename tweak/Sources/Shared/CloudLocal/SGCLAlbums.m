#import "SGCLAlbums.h"
#import "SGCLDownloadManager.h"

NSNotificationName const SGCLAlbumsDidChangeNotification = @"spotifyglass.cloudlocal.albums";
static NSString *const kSGCLAlbumsKey = @"spotifyglass.cloudlocal.albums";
static NSString *const kSGCLAlbumAssignmentsKey = @"spotifyglass.cloudlocal.albumAssignments";
static NSString *const kSGCLManagedDownloadsKey = @"spotifyglass.cloudlocal.managedDownloads";

static NSString *SGCLCleanAlbumName(NSString *name) {
    NSString *clean = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (clean.length <= 80) return clean;
    NSRange range = [clean rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 80)];
    return [clean substringWithRange:range];
}

static NSString *SGCLSafeFolderName(NSString *name) {
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar c = [name characterAtIndex:i];
        [safe appendString:(c == '/' || c == ':' || c == '\\' || c < 32) ? @"_" : [NSString stringWithCharacters:&c length:1]];
    }
    NSString *t = [safe stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    while ([t hasPrefix:@"."]) t = [t substringFromIndex:1];
    return t.length ? t : @"Album";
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

- (NSMutableDictionary<NSString *, NSDictionary *> *)managedDownloads {
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:kSGCLManagedDownloadsKey];
    return [saved isKindOfClass:NSDictionary.class] ? [saved mutableCopy] : [NSMutableDictionary dictionary];
}

- (NSURL *)uniqueDestinationInDirectory:(NSURL *)directory forFilename:(NSString *)filename {
    NSURL *target = [directory URLByAppendingPathComponent:filename isDirectory:NO];
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files fileExistsAtPath:target.path]) return target;

    NSString *base = [filename stringByDeletingPathExtension];
    NSString *extension = filename.pathExtension;
    for (NSInteger i = 2; i < 10000; i++) {
        NSString *candidateName = extension.length
            ? [NSString stringWithFormat:@"%@ %ld.%@", base, (long)i, extension]
            : [NSString stringWithFormat:@"%@ %ld", base, (long)i];
        target = [directory URLByAppendingPathComponent:candidateName isDirectory:NO];
        if (![files fileExistsAtPath:target.path]) return target;
    }
    return nil;
}

- (BOOL)moveIdentifier:(NSString *)identifier toAlbum:(NSString *)album {
    NSMutableDictionary<NSString *, NSDictionary *> *managed = [self managedDownloads];
    NSDictionary *entry = managed[identifier];
    NSString *relativeName = [entry[@"filename"] isKindOfClass:NSString.class] ? entry[@"filename"] : nil;
    if (!relativeName.length) return NO;

    NSURL *root = [SGCLDownloadManager.destinationDirectory standardizedURL];
    NSURL *source = [root URLByAppendingPathComponent:relativeName isDirectory:NO];
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files fileExistsAtPath:source.path]) return NO;

    NSURL *directory = root;
    NSString *folderName = album.length ? SGCLSafeFolderName(album) : nil;
    if (folderName.length) {
        directory = [root URLByAppendingPathComponent:folderName isDirectory:YES];
        NSError *directoryError = nil;
        if (![files createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&directoryError]) return NO;
    }

    NSString *filename = source.lastPathComponent;
    NSString *sourceParent = [[source URLByDeletingLastPathComponent] standardizedURL].path;
    NSString *targetParent = [directory standardizedURL].path;
    NSURL *target = [sourceParent isEqualToString:targetParent]
        ? source
        : [self uniqueDestinationInDirectory:directory forFilename:filename];
    if (!target) return NO;

    if (![target.path isEqualToString:source.path]) {
        NSError *moveError = nil;
        if (![files moveItemAtURL:source toURL:target error:&moveError]) return NO;
    }

    NSString *newRelativeName = folderName.length
        ? [folderName stringByAppendingPathComponent:target.lastPathComponent]
        : target.lastPathComponent;
    NSMutableDictionary *updatedEntry = [entry mutableCopy];
    updatedEntry[@"filename"] = newRelativeName;
    managed[identifier] = updatedEntry;
    [NSUserDefaults.standardUserDefaults setObject:managed forKey:kSGCLManagedDownloadsKey];
    return YES;
}

- (void)moveIdentifierToRoot:(NSString *)identifier {
    [self moveIdentifier:identifier toAlbum:nil];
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
        if ([map[identifier] isEqual:existing]) {
            [self moveIdentifierToRoot:identifier];
            [map removeObjectForKey:identifier];
        }
    }
    [NSUserDefaults.standardUserDefaults setObject:names forKey:kSGCLAlbumsKey];
    [NSUserDefaults.standardUserDefaults setObject:map forKey:kSGCLAlbumAssignmentsKey];
    NSString *folderName = SGCLSafeFolderName(existing);
    NSURL *folder = [[SGCLDownloadManager.destinationDirectory standardizedURL] URLByAppendingPathComponent:folderName isDirectory:YES];
    NSArray<NSURL *> *remaining = [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    if (remaining.count == 0) [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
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
    if (![self moveIdentifier:identifier toAlbum:name]) {
        [map removeObjectForKey:identifier];
    } else if (name) {
        map[identifier] = name;
    } else {
        [map removeObjectForKey:identifier];
    }
    [NSUserDefaults.standardUserDefaults setObject:map forKey:kSGCLAlbumAssignmentsKey];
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
    } else if (status.state == SGCLDownloadFailed) {
        [self.pendingItems removeObjectForKey:identifier];
        [self.pendingAlbums removeObjectForKey:identifier];
    }
}

@end
