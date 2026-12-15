#import <Foundation/Foundation.h>
#import "SGCLDriveClient.h"

typedef NS_ENUM(NSInteger, SGCLDownloadState) { SGCLDownloadIdle, SGCLDownloadRunning, SGCLDownloadDone, SGCLDownloadFailed };

extern NSNotificationName const SGCLDownloadDidChangeNotification;   // object = the SGCLDriveItem's identifier

@interface SGCLDownloadStatus : NSObject
@property (nonatomic) SGCLDownloadState state;
@property (nonatomic) double progress;          // 0...1, or -1 when the size is unknown
@property (nonatomic, copy) NSString *message;  // the failure, or "Already in Local Files"
@end

@interface SGCLDownloadManager : NSObject
+ (instancetype)shared;
// Spotify's Documents directory (plus SGCLDestinationSubpath): where Local Files looks.
+ (NSURL *)destinationDirectory;
- (NSArray<SGCLDriveItem *> *)downloadedItems;
- (SGCLDownloadStatus *)statusForItem:(SGCLDriveItem *)item;
// A file already running is ignored; a file already on disk is reported done without a download.
- (void)download:(SGCLDriveItem *)item;
- (void)retry:(SGCLDriveItem *)item;
// Only removes files downloaded and tracked by CloudLocal.
- (BOOL)canRemoveDownloadedItem:(SGCLDriveItem *)item;
- (void)removeDownloadedItem:(SGCLDriveItem *)item completion:(void (^)(NSError *error))completion;
- (BOOL)isAlbumActive:(NSString *)album;
- (NSError *)setAlbum:(NSString *)album active:(BOOL)active;
- (NSError *)setIdentifier:(NSString *)identifier active:(BOOL)active;
@end
