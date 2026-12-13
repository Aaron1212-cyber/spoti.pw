#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Converts a FLAC file to a 192 kbps MP3 using bundled libFLAC and LAME.
// Returns NO and populates error when decoding or encoding fails.
BOOL SGCLConvertFLACToMP3(NSURL *sourceURL, NSURL *destinationURL, NSError **error);

NS_ASSUME_NONNULL_END
