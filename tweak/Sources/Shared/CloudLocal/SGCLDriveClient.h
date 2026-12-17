#import <Foundation/Foundation.h>

extern NSString *const SGCLErrorDomain;
enum { SGCLErrorSignedOut = 1, SGCLErrorAPI = 2, SGCLErrorCancelled = 3 };

@interface SGCLDriveItem : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *mimeType;
@property (nonatomic, copy) NSString *targetIdentifier; // populated for Drive shortcuts
@property (nonatomic, copy) NSString *targetMimeType;   // populated for Drive shortcuts
@property (nonatomic, copy) NSString *thumbnailURL;      // Drive-generated preview/cover, when available
@property (nonatomic, readonly) BOOL isAudio;
@property (nonatomic) long long size;            // -1 unknown
@property (nonatomic, strong) NSDate *modified;
@property (nonatomic, readonly) BOOL isFolder;
@end

@interface SGCLDriveClient : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) BOOL signedIn;
- (void)signInWithCompletion:(void (^)(NSError *error))completion;
- (void)signOut;
// folderID nil = My Drive root; query non-empty = a search across Drive (audio files only).
- (void)listFolder:(NSString *)folderID query:(NSString *)query completion:(void (^)(NSArray<SGCLDriveItem *> *items, NSError *error))completion;
// An authorised request; refreshes an expired token first. Used by the download manager.
- (void)authorizedRequestForURL:(NSURL *)url completion:(void (^)(NSMutableURLRequest *request, NSError *error))completion;
- (void)invalidateAccessToken;
// Fetches history.md (or legacy history.txt) from a Drive album folder and caches it until Drive's modifiedTime changes.
- (void)loadHistoryForFolder:(NSString *)folderID completion:(void (^)(NSString *markdown, NSError *error))completion;
@end
