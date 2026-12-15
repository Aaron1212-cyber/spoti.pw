// CloudLocal albums group downloads and control whether managed tracks live in Spotify Documents or private storage.
#import <Foundation/Foundation.h>
#import "SGCLDriveClient.h"

extern NSNotificationName const SGCLAlbumsDidChangeNotification;

@interface SGCLAlbums : NSObject
+ (instancetype)shared;
- (NSArray<NSString *> *)albumNames;
- (NSString *)createAlbumNamed:(NSString *)name;
- (void)deleteAlbumNamed:(NSString *)name;
- (NSString *)albumForIdentifier:(NSString *)identifier;
- (void)assignIdentifier:(NSString *)identifier toAlbum:(NSString *)album;
- (void)setPendingAlbum:(NSString *)album forItem:(SGCLDriveItem *)item;
- (NSString *)pendingAlbumForIdentifier:(NSString *)identifier;
- (void)pruneKeepingIdentifiers:(NSSet<NSString *> *)identifiers;
@end
