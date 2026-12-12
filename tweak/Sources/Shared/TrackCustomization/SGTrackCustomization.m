#import "SGTrackCustomization.h"
NSNotificationName const SGTrackCustomizationDidChangeNotification = @"spotifyglass.trackCustomization.didChange";
static NSString *const kFolder = @"spoti.pw/TrackCustomization/Videos";
static NSString *const kIndex = @"spoti.pw/TrackCustomization/tracks.json";
static NSURL *path(NSString *s) { NSURL *base=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject; return [base URLByAppendingPathComponent:s]; }
static NSURL *folder(void) { NSURL *u=path(kFolder); [NSFileManager.defaultManager createDirectoryAtURL:u withIntermediateDirectories:YES attributes:nil error:nil]; [u setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil]; return u; }
static NSURL *indexFile(void) { NSURL *u=path(kIndex); [NSFileManager.defaultManager createDirectoryAtURL:u.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil]; [u.URLByDeletingLastPathComponent setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil]; return u; }
static NSMutableDictionary *readIndex(void) {
 NSData *d=[NSData dataWithContentsOfURL:indexFile()]; NSError *decodeError=nil; id obj=d?[NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:&decodeError]:nil;
 if (d && (![obj isKindOfClass:NSDictionary.class] || decodeError)) { NSURL *saved=[indexFile() URLByAppendingPathExtension:[NSString stringWithFormat:@"corrupt-%@",NSUUID.UUID.UUIDString]]; [NSFileManager.defaultManager moveItemAtURL:indexFile() toURL:saved error:nil]; }
 NSMutableDictionary *out=[NSMutableDictionary dictionary];
 if ([obj isKindOfClass:NSDictionary.class]) [obj enumerateKeysAndObjectsUsingBlock:^(id k,id v,BOOL *stop) {
  NSString *ext=[v isKindOfClass:NSString.class]? [v pathExtension].lowercaseString:nil;
  if ([k isKindOfClass:NSString.class] && [v isKindOfClass:NSString.class] && [((NSString *)v).lastPathComponent isEqualToString:(NSString *)v] && [@[@"mp4",@"mov",@"m4v"] containsObject:ext]) out[k]=v;
 }];
 return out;
}
static BOOL writeIndex(NSDictionary *d) { NSData *b=[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:nil]; return b && [b writeToURL:indexFile() options:NSDataWritingAtomic error:nil]; }
NSURL *SGTrackCustomizationVideoURL(NSString *uri) { NSString *n=uri.length?readIndex()[uri]:nil; NSURL *u=n?[folder() URLByAppendingPathComponent:n]:nil; return u && [NSFileManager.defaultManager fileExistsAtPath:u.path]?u:nil; }
BOOL SGTrackCustomizationSetVideo(NSString *uri, NSURL *source, NSError **error) {
 if (!uri.length || !source.isFileURL) { if(error)*error=[NSError errorWithDomain:@"SGTrackCustomization" code:1 userInfo:@{NSLocalizedDescriptionKey:@"A track and local video file are required."}]; return NO; }
 NSString *ext=source.pathExtension.lowercaseString; if(![@[@"mp4",@"mov",@"m4v"] containsObject:ext]) { if(error)*error=[NSError errorWithDomain:@"SGTrackCustomization" code:3 userInfo:@{NSLocalizedDescriptionKey:@"Choose an MP4, MOV or M4V video."}]; return NO; }
 BOOL access=[source startAccessingSecurityScopedResource];
 NSString *name=[NSString stringWithFormat:@"%@.%@",NSUUID.UUID.UUIDString,ext]; NSURL *dest=[folder() URLByAppendingPathComponent:name]; NSError *copy=nil;
 BOOL ok=[NSFileManager.defaultManager copyItemAtURL:source toURL:dest error:&copy]; if(access)[source stopAccessingSecurityScopedResource]; if(!ok){if(error)*error=copy;return NO;}
 [dest setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil]; NSMutableDictionary *idx=readIndex(); NSString *old=idx[uri]; idx[uri]=name;
 if(!writeIndex(idx)){[NSFileManager.defaultManager removeItemAtURL:dest error:nil];if(error)*error=[NSError errorWithDomain:@"SGTrackCustomization" code:2 userInfo:@{NSLocalizedDescriptionKey:@"Could not save the track assignment."}];return NO;}
 if(old)[NSFileManager.defaultManager removeItemAtURL:[folder() URLByAppendingPathComponent:old] error:nil];
 [NSNotificationCenter.defaultCenter postNotificationName:SGTrackCustomizationDidChangeNotification object:uri]; return YES;
}
void SGTrackCustomizationRemoveVideo(NSString *uri) { if(!uri.length)return; NSMutableDictionary *idx=readIndex(); NSString *old=idx[uri]; if(!old)return; [idx removeObjectForKey:uri]; writeIndex(idx); [NSFileManager.defaultManager removeItemAtURL:[folder() URLByAppendingPathComponent:old] error:nil]; [NSNotificationCenter.defaultCenter postNotificationName:SGTrackCustomizationDidChangeNotification object:uri]; }
void SGTrackCustomizationRemoveAllVideos(void) { NSMutableDictionary *idx=readIndex(); if(!idx.count)return; [idx removeAllObjects]; writeIndex(idx); [NSFileManager.defaultManager removeItemAtURL:folder() error:nil]; [folder() path]; [NSNotificationCenter.defaultCenter postNotificationName:SGTrackCustomizationDidChangeNotification object:nil]; }
