#import "SGCLDriveClient.h"
#import "SGCLConfig.h"
#import "SGCLKeychain.h"
#import <AuthenticationServices/AuthenticationServices.h>
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import <UIKit/UIKit.h>

NSString *const SGCLErrorDomain = @"SGCLErrorDomain";

@implementation SGCLDriveItem
- (BOOL)isFolder {
    NSString *type = [self.mimeType isEqualToString:@"application/vnd.google-apps.shortcut"] ? self.targetMimeType : self.mimeType;
    return [type isEqualToString:@"application/vnd.google-apps.folder"];
}
- (BOOL)isAudio {
    NSString *type = [self.mimeType isEqualToString:@"application/vnd.google-apps.shortcut"] ? self.targetMimeType : self.mimeType;
    return [type hasPrefix:@"audio/"];
}
@end

@interface SGCLDriveClient () <ASWebAuthenticationPresentationContextProviding>
@property (nonatomic, copy) NSString *accessToken;
@property (nonatomic, strong) NSDate *accessExpiry;
@property (nonatomic, copy) NSString *codeVerifier;
@property (nonatomic, strong) ASWebAuthenticationSession *authSession;
@end

@implementation SGCLDriveClient

+ (instancetype)shared {
    static SGCLDriveClient *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [SGCLDriveClient new]; });
    return c;
}

- (BOOL)signedIn {
    return SGCLKeychain.refreshToken.length > 0 || self.accessToken.length > 0;
}

#pragma mark Sign-in (PKCE)

static NSString *SGCLRandomString(NSUInteger len) {
    static const char charset[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~";
    uint8_t *bytes = calloc(len, sizeof(uint8_t));
    if (!bytes) return nil;
    OSStatus status = SecRandomCopyBytes(kSecRandomDefault, len, bytes);
    if (status != errSecSuccess) {
        free(bytes);
        return nil;
    }
    NSMutableString *s = [NSMutableString stringWithCapacity:len];
    for (NSUInteger i = 0; i < len; i++)
        [s appendFormat:@"%c", charset[bytes[i] % (sizeof(charset) - 1)]];
    free(bytes);
    return s;
}

static NSString *SGCLBase64URL(NSData *data) {
    NSString *s = [data base64EncodedStringWithOptions:0];
    s = [[s stringByReplacingOccurrencesOfString:@"+" withString:@"-"]
             stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"="]];
}

static NSString *SGCLSHA256Base64URL(NSString *input) {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return SGCLBase64URL([NSData dataWithBytes:digest length:CC_SHA256_DIGEST_LENGTH]);
}

- (void)signInWithCompletion:(void (^)(NSError *))completion {
    self.codeVerifier = SGCLRandomString(64);
    if (!self.codeVerifier.length) {
        completion([NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorAPI userInfo:@{NSLocalizedDescriptionKey: @"Could not generate secure OAuth verifier"}]);
        return;
    }
    NSString *challenge = SGCLSHA256Base64URL(self.codeVerifier);
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://accounts.google.com/o/oauth2/v2/auth"];
    c.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"client_id" value:SGCLClientID],
        [NSURLQueryItem queryItemWithName:@"redirect_uri" value:SGCLRedirectURI],
        [NSURLQueryItem queryItemWithName:@"response_type" value:@"code"],
        [NSURLQueryItem queryItemWithName:@"scope" value:SGCLScope],
        [NSURLQueryItem queryItemWithName:@"code_challenge" value:challenge],
        [NSURLQueryItem queryItemWithName:@"code_challenge_method" value:@"S256"],
        [NSURLQueryItem queryItemWithName:@"access_type" value:@"offline"],
        [NSURLQueryItem queryItemWithName:@"prompt" value:@"consent"],
    ];
    __weak typeof(self) weakSelf = self;
    self.authSession = [[ASWebAuthenticationSession alloc] initWithURL:c.URL
                                                     callbackURLScheme:SGCLReversedClientID
                                                     completionHandler:^(NSURL *callbackURL, NSError *error) {
        weakSelf.authSession = nil;
        if (error) { completion(error); return; }
        NSURLComponents *cb = [NSURLComponents componentsWithURL:callbackURL resolvingAgainstBaseURL:NO];
        NSString *code = nil;
        for (NSURLQueryItem *q in cb.queryItems) if ([q.name isEqualToString:@"code"]) code = q.value;
        if (!code.length) {
            completion([NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorAPI userInfo:@{NSLocalizedDescriptionKey: @"No code in callback"}]);
            return;
        }
        [weakSelf exchangeCode:code completion:completion];
    }];
    self.authSession.presentationContextProvider = self;
    self.authSession.prefersEphemeralWebBrowserSession = NO;
    [self.authSession start];
}

- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        for (UIWindow *window in windowScene.windows)
            if (window.isKeyWindow) return window;
        if (windowScene.windows.firstObject) return windowScene.windows.firstObject;
    }
    return [UIWindow new];
}

- (void)exchangeCode:(NSString *)code completion:(void (^)(NSError *))completion {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://oauth2.googleapis.com/token"]];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    NSString *body = [NSString stringWithFormat:@"code=%@&client_id=%@&redirect_uri=%@&grant_type=authorization_code&code_verifier=%@",
                      [code stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet],
                      SGCLClientID, SGCLRedirectURI, self.codeVerifier];
    req.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) { completion(error); return; }
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSString *access = json[@"access_token"];
            NSString *refresh = json[@"refresh_token"];
            NSNumber *expires = json[@"expires_in"];
            if (!access.length) {
                completion([NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorAPI userInfo:@{NSLocalizedDescriptionKey: json[@"error_description"] ?: @"Token exchange failed"}]);
                return;
            }
            self.accessToken = access;
            self.accessExpiry = [NSDate dateWithTimeIntervalSinceNow:expires.doubleValue - 60];
            if (refresh.length) [SGCLKeychain setRefreshToken:refresh];
            completion(nil);
        });
    }] resume];
}

- (void)signOut {
    self.accessToken = nil;
    self.accessExpiry = nil;
    [SGCLKeychain clear];
}

- (void)invalidateAccessToken {
    self.accessToken = nil;
    self.accessExpiry = nil;
}

#pragma mark Token refresh

- (void)ensureAccessToken:(void (^)(NSString *token, NSError *error))completion {
    if (self.accessToken.length && self.accessExpiry.timeIntervalSinceNow > 0) {
        completion(self.accessToken, nil);
        return;
    }
    NSString *refresh = SGCLKeychain.refreshToken;
    if (!refresh.length) {
        completion(nil, [NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorSignedOut userInfo:@{NSLocalizedDescriptionKey: @"Not signed in"}]);
        return;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://oauth2.googleapis.com/token"]];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    NSString *body = [NSString stringWithFormat:@"refresh_token=%@&client_id=%@&grant_type=refresh_token",
                      [refresh stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet], SGCLClientID];
    req.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) { completion(nil, error); return; }
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSString *access = json[@"access_token"];
            NSNumber *expires = json[@"expires_in"];
            if (!access.length) {
                [SGCLKeychain clear];
                completion(nil, [NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorSignedOut userInfo:@{NSLocalizedDescriptionKey: @"Refresh failed"}]);
                return;
            }
            self.accessToken = access;
            self.accessExpiry = [NSDate dateWithTimeIntervalSinceNow:expires.doubleValue - 60];
            completion(access, nil);
        });
    }] resume];
}

- (void)authorizedRequestForURL:(NSURL *)url completion:(void (^)(NSMutableURLRequest *, NSError *))completion {
    [self ensureAccessToken:^(NSString *token, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        [req setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
        completion(req, nil);
    }];
}

#pragma mark List / search

- (void)listFolder:(NSString *)folderID query:(NSString *)query completion:(void (^)(NSArray<SGCLDriveItem *> *, NSError *))completion {
    [self listFolder:folderID query:query pageToken:nil accumulated:[NSMutableArray array] retried:NO completion:completion];
}

- (void)listFolder:(NSString *)folderID query:(NSString *)query pageToken:(NSString *)pageToken
      accumulated:(NSMutableArray *)acc retried:(BOOL)retried
       completion:(void (^)(NSArray<SGCLDriveItem *> *, NSError *))completion {
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://www.googleapis.com/drive/v3/files"];
    NSMutableArray *items = [NSMutableArray array];
    NSString *q;
    if (query.length) {
        // Smart global search: every word must occur in the file or folder name.
        // This supports multi-word artist/album/track searches without requiring an exact phrase.
        NSMutableArray<NSString *> *terms = [NSMutableArray array];
        for (NSString *raw in [query componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
            NSString *term = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (term.length) {
                NSString *escaped = [term stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];
                [terms addObject:[NSString stringWithFormat:@"name contains '%@'", escaped]];
            }
        }
        NSString *nameQuery = terms.count ? [terms componentsJoinedByString:@" and "] : @"name contains ''";
        q = [NSString stringWithFormat:@"(mimeType contains 'audio/' or mimeType = 'application/vnd.google-apps.folder' or mimeType = 'application/vnd.google-apps.shortcut') and (%@) and trashed = false", nameQuery];
    } else if (!folderID.length) {
        // The root listing in Drive does not include items shared directly with the
        // account. Include those as well so shared folders are visible at the top level.
        q = @"('root' in parents or sharedWithMe) and (mimeType contains 'audio/' or mimeType = 'application/vnd.google-apps.folder' or mimeType = 'application/vnd.google-apps.shortcut') and trashed = false";
    } else {
        q = [NSString stringWithFormat:@"'%@' in parents and (mimeType contains 'audio/' or mimeType = 'application/vnd.google-apps.folder' or mimeType = 'application/vnd.google-apps.shortcut') and trashed = false", folderID];
    }
    [items addObject:[NSURLQueryItem queryItemWithName:@"q" value:q]];
    [items addObject:[NSURLQueryItem queryItemWithName:@"includeItemsFromAllDrives" value:@"true"]];
    [items addObject:[NSURLQueryItem queryItemWithName:@"supportsAllDrives" value:@"true"]];
    [items addObject:[NSURLQueryItem queryItemWithName:@"fields" value:@"nextPageToken,files(id,name,mimeType,size,modifiedTime,thumbnailLink,shortcutDetails(targetId,targetMimeType))"]] ;
    [items addObject:[NSURLQueryItem queryItemWithName:@"pageSize" value:@"100"]];
    [items addObject:[NSURLQueryItem queryItemWithName:@"orderBy" value:@"folder,name_natural"]];
    if (pageToken.length) [items addObject:[NSURLQueryItem queryItemWithName:@"pageToken" value:pageToken]];
    c.queryItems = items;

    [self authorizedRequestForURL:c.URL completion:^(NSMutableURLRequest *req, NSError *error) {
        if (error) { completion(nil, error); return; }
        [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (err) { completion(nil, err); return; }
                NSHTTPURLResponse *http = (NSHTTPURLResponse *)resp;
                if (http.statusCode == 401 && !retried) {
                    [self invalidateAccessToken];
                    [self listFolder:folderID query:query pageToken:pageToken accumulated:acc retried:YES completion:completion];
                    return;
                }
                if (http.statusCode >= 400) {
                    NSString *msg = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"API error";
                    completion(nil, [NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorAPI userInfo:@{NSLocalizedDescriptionKey: msg}]);
                    return;
                }
                NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                for (NSDictionary *f in json[@"files"]) {
                    SGCLDriveItem *item = [SGCLDriveItem new];
                    item.identifier = f[@"id"];
                    item.name = f[@"name"];
                    item.mimeType = f[@"mimeType"];
                    NSDictionary *shortcut = f[@"shortcutDetails"];
                    item.targetIdentifier = shortcut[@"targetId"];
                    item.targetMimeType = shortcut[@"targetMimeType"];
                    item.thumbnailURL = f[@"thumbnailLink"];
                    if ([item.mimeType isEqualToString:@"application/vnd.google-apps.shortcut"] && !item.isFolder && !item.isAudio) continue;
                    item.size = f[@"size"] ? [f[@"size"] longLongValue] : -1;
                    if (f[@"modifiedTime"]) {
                        NSISO8601DateFormatter *fmt = [NSISO8601DateFormatter new];
                        item.modified = [fmt dateFromString:f[@"modifiedTime"]];
                    }
                    [acc addObject:item];
                }
                NSString *next = json[@"nextPageToken"];
                if (next.length) {
                    [self listFolder:folderID query:query pageToken:next accumulated:acc retried:NO completion:completion];
                } else {
                    completion(acc, nil);
                }
            });
        }] resume];
    }];
}

#pragma mark Album history

- (NSURL *)historyCacheDirectory {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *directory = [support URLByAppendingPathComponent:@"CloudLocal/DriveHistory" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
    return directory;
}

- (void)loadHistoryForFolder:(NSString *)folderID completion:(void (^)(NSString *, NSError *))completion {
    if (!folderID.length) {
        completion(nil, [NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorAPI userInfo:@{NSLocalizedDescriptionKey:@"Missing Drive album folder ID."}]);
        return;
    }
    NSURL *cacheURL = [[self historyCacheDirectory] URLByAppendingPathComponent:
        [[folderID dataUsingEncoding:NSUTF8StringEncoding].base64EncodedStringWithOptions:0 stringByReplacingOccurrencesOfString:@"/" withString:@"_"]];
    NSURL *metaURL = [cacheURL URLByAppendingPathExtension:@"json"];
    NSURL *textURL = [cacheURL URLByAppendingPathExtension:@"md"];
    NSDictionary *cached = [NSDictionary dictionaryWithContentsOfURL:metaURL];
    NSURLComponents *list = [NSURLComponents componentsWithString:@"https://www.googleapis.com/drive/v3/files"];
    list.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"q" value:[NSString stringWithFormat:@"'%@' in parents and (name = 'history.md' or name = 'history.txt') and trashed = false", folderID]],
        [NSURLQueryItem queryItemWithName:@"fields" value:@"files(id,name,modifiedTime)"],
        [NSURLQueryItem queryItemWithName:@"pageSize" value:@"10"],
        [NSURLQueryItem queryItemWithName:@"supportsAllDrives" value:@"true"],
        [NSURLQueryItem queryItemWithName:@"includeItemsFromAllDrives" value:@"true"]
    ];
    [self authorizedRequestForURL:list.URL completion:^(NSMutableURLRequest *request, NSError *requestError) {
        if (requestError) { completion(nil, requestError); return; }
        [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (error) { completion(nil, error); return; }
                NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
                if (http.statusCode == 401) {
                    [self invalidateAccessToken];
                    [self loadHistoryForFolder:folderID completion:completion];
                    return;
                }
                if (http.statusCode < 200 || http.statusCode >= 300) {
                    completion(nil, [NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorAPI userInfo:@{NSLocalizedDescriptionKey:@"Could not look up history.md in this Drive album."}]);
                    return;
                }
                NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                NSArray *files = json[@"files"];
                NSDictionary *chosen = nil;
                for (NSDictionary *file in files) if ([file[@"name"] isEqualToString:@"history.md"]) { chosen = file; break; }
                if (!chosen) for (NSDictionary *file in files) if ([file[@"name"] isEqualToString:@"history.txt"]) { chosen = file; break; }
                if (!chosen) { completion(@"", nil); return; }
                NSString *fileID = chosen[@"id"];
                NSString *modified = chosen[@"modifiedTime"] ?: @"";
                if ([cached[@"fileID"] isEqualToString:fileID] && [cached[@"modifiedTime"] isEqualToString:modified]) {
                    NSString *saved = [NSString stringWithContentsOfURL:textURL encoding:NSUTF8StringEncoding error:nil];
                    if (saved) { completion(saved, nil); return; }
                }
                NSURL *contentURL = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.googleapis.com/drive/v3/files/%@?alt=media", fileID]];
                [self authorizedRequestForURL:contentURL completion:^(NSMutableURLRequest *contentRequest, NSError *authError) {
                    if (authError) { completion(nil, authError); return; }
                    [[NSURLSession.sharedSession dataTaskWithRequest:contentRequest completionHandler:^(NSData *body, NSURLResponse *contentResponse, NSError *contentError) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            NSHTTPURLResponse *contentHTTP = (NSHTTPURLResponse *)contentResponse;
                            if (contentError || !contentHTTP || contentHTTP.statusCode < 200 || contentHTTP.statusCode >= 300) {
                                completion(nil, contentError ?: [NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorAPI userInfo:@{NSLocalizedDescriptionKey:@"Could not download the album history file."}]);
                                return;
                            }
                            NSString *markdown = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
                            if (!markdown) {
                                completion(nil, [NSError errorWithDomain:SGCLErrorDomain code:SGCLErrorAPI userInfo:@{NSLocalizedDescriptionKey:@"history.md is not valid UTF-8 text."}]);
                                return;
                            }
                            [markdown writeToURL:textURL atomically:YES encoding:NSUTF8StringEncoding error:nil];
                            [[NSDictionary dictionaryWithObjectsAndKeys:fileID, @"fileID", modified, @"modifiedTime", nil] writeToURL:metaURL atomically:YES];
                            completion(markdown, nil);
                        });
                    }] resume];
                }];
            });
        }] resume];
    }];
}

@end
