// CloudLocal albums group downloads in the browser without moving files from Spotify's Documents root.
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
