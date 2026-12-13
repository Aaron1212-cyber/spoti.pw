// CloudLocal: Google Drive into Spotify's own Local Files, shared by both looks.
//
//     SGCLKeychain.m        the refresh token, in the Keychain, never in defaults or in source
//     SGCLDriveClient.m     Google sign-in (PKCE), folder listing, search, token refresh
//     SGCLDownloadManager.m streaming downloads into Spotify's Documents directory
//
// The OAuth values are CloudLocal's own (GoogleDriveTestApp/GoogleOAuth.swift), unchanged.
// Threading: callbacks arrive on the main thread.
#import <Foundation/Foundation.h>

#define SGCLClientID @"918514204698-pgvalo3njfe4jhhn2fhcq4ka50g027nj.apps.googleusercontent.com"
#define SGCLReversedClientID @"com.googleusercontent.apps.918514204698-pgvalo3njfe4jhhn2fhcq4ka50g027nj"
#define SGCLRedirectURI SGCLReversedClientID @":/oauth2redirect"
#define SGCLScope @"https://www.googleapis.com/auth/drive.readonly"

// Subfolder of Spotify's Documents the files go in; @"" is Documents itself. Confirmed on device with
// CloudLocalFetch v0.1.0: it placed a test MP3 directly in Spotify's Documents root (depth 0), and
// Spotify's Local Files scanner found it and played it, including after a relaunch.
#define SGCLDestinationSubpath @""

// Spotify flattens nested Local Files folders in its UI, so CloudLocal albums are virtual browser groups.
