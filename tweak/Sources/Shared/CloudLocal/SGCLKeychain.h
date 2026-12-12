#import <Foundation/Foundation.h>

@interface SGCLKeychain : NSObject
+ (NSString *)refreshToken;
+ (void)setRefreshToken:(NSString *)token;
+ (void)clear;
@end
