#import <Foundation/Foundation.h>
extern NSNotificationName const SGTrackCustomizationDidChangeNotification;
BOOL SGTrackCustomizationSetVideo(NSString *trackURI, NSURL *sourceURL, NSError **error);
void SGTrackCustomizationRemoveVideo(NSString *trackURI);
void SGTrackCustomizationRemoveAllVideos(void);
NSURL *SGTrackCustomizationVideoURL(NSString *trackURI);
