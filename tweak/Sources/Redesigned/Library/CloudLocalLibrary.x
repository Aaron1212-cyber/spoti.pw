// CloudLocal's Google Drive and downloaded-audio browser.
// All downloaded audio is delegated to SGCLDownloadManager, which writes into Spotify Documents.
#import "Shared/CloudLocal/SGCLBrowser.h"
#import "Shared/CloudLocal/SGCLDriveClient.h"
#import "Shared/CloudLocal/SGCLDownloadManager.h"
#import "Shared/CloudLocal/SGCLAlbums.h"
#import "spotifyglass-Swift.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <math.h>

@interface SGCLHistoryViewController : UIViewController
@property(nonatomic, copy) NSString *historyMarkdown;
@end
@implementation SGCLHistoryViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = @"Album Information";
    UITextView *text = [UITextView new];
    text.translatesAutoresizingMaskIntoConstraints = NO;
    text.editable = NO;
    text.selectable = YES;
    text.backgroundColor = UIColor.clearColor;
    text.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    NSError *markdownError = nil;
    if (@available(iOS 15.0, *)) {
        NSAttributedStringMarkdownParsingOptions *options = [[NSAttributedStringMarkdownParsingOptions alloc] init];
        NSAttributedString *formatted = [[NSAttributedString alloc] initWithMarkdownString:self.historyMarkdown ?: @""
            options:options baseURL:nil error:&markdownError];
        if (formatted) text.attributedText = formatted;
        else text.text = self.historyMarkdown ?: @"No album history was found.";
    } else {
        text.text = self.historyMarkdown ?: @"No album history was found.";
    }
    [self.view addSubview:text];
    [NSLayoutConstraint activateConstraints:@[
        [text.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:18],
        [text.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-18],
        [text.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12],
        [text.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12]
    ]];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
        target:self action:@selector(close)];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

@interface SGCLDriveCell : UITableViewCell
@property(nonatomic, strong) UIImageView *coverView;
@property(nonatomic, strong) UILabel *nameLabel;
@property(nonatomic, strong) UILabel *detailLabel;
@property(nonatomic, copy) NSString *representedIdentifier;
@property(nonatomic, copy) NSString *representedFolderID;
@property(nonatomic, strong) UIButton *infoButton;
@end
@implementation SGCLDriveCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = UIColor.clearColor;
        self.contentView.backgroundColor = UIColor.clearColor;
        _coverView = [UIImageView new]; _coverView.translatesAutoresizingMaskIntoConstraints = NO;
        _coverView.contentMode = UIViewContentModeScaleAspectFill; _coverView.clipsToBounds = YES;
        _coverView.layer.cornerRadius = 7; _coverView.tintColor = UIColor.secondaryLabelColor;
        _coverView.backgroundColor = UIColor.tertiarySystemFillColor;
        _nameLabel = [UILabel new]; _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _nameLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        _nameLabel.textColor = UIColor.labelColor; _nameLabel.numberOfLines = 2;
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _detailLabel = [UILabel new]; _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _detailLabel.font = [UIFont systemFontOfSize:13]; _detailLabel.textColor = UIColor.secondaryLabelColor;
        _detailLabel.numberOfLines = 1; _detailLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _infoButton = [UIButton buttonWithType:UIButtonTypeInfoLight];
        _infoButton.translatesAutoresizingMaskIntoConstraints = NO;
        _infoButton.hidden = YES;
        [self.contentView addSubview:_coverView]; [self.contentView addSubview:_nameLabel]; [self.contentView addSubview:_detailLabel]; [self.contentView addSubview:_infoButton];
        [NSLayoutConstraint activateConstraints:@[
            [_coverView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12],
            [_coverView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_coverView.widthAnchor constraintEqualToConstant:56], [_coverView.heightAnchor constraintEqualToConstant:56],
            [_nameLabel.leadingAnchor constraintEqualToAnchor:_coverView.trailingAnchor constant:12],
            [_nameLabel.trailingAnchor constraintEqualToAnchor:self.infoButton.leadingAnchor constant:-8],
            [_infoButton.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12],
            [_infoButton.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_infoButton.widthAnchor constraintEqualToConstant:30], [_infoButton.heightAnchor constraintEqualToConstant:30],
            [_nameLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:7],
            [_nameLabel.heightAnchor constraintLessThanOrEqualToConstant:40],
            [_detailLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
            [_detailLabel.trailingAnchor constraintEqualToAnchor:_nameLabel.trailingAnchor],
            [_detailLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:2],
            [_detailLabel.bottomAnchor constraintLessThanOrEqualToAnchor:self.contentView.bottomAnchor constant:-7]
        ]];
    }
    return self;
}
@end

static NSCache<NSString *, UIImage *> *SGCLArtworkCache(void) {
    static NSCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 250; });
    return cache;
}

@interface SGCLBrowserController : UIViewController <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>
@property(nonatomic, copy) NSString *folderID;
@property(nonatomic, copy) NSString *folderName;
@property(nonatomic, copy) NSString *query;
@property(nonatomic, strong) NSArray<SGCLDriveItem *> *items;
@property(nonatomic, strong) NSArray<NSString *> *sectionTitles;                 // "" = no header
@property(nonatomic, strong) NSArray<NSArray<SGCLDriveItem *> *> *sectionRows;   // what the table shows
@property(nonatomic, strong) NSDictionary<NSString *, NSArray<SGCLDriveItem *> *> *variantsByIdentifier;
@property(nonatomic, copy) NSArray<NSString *> *albumFolderNames;                // "" = unassigned tracks
@property(nonatomic, copy) NSDictionary<NSString *, NSNumber *> *albumTrackCounts;
@property(nonatomic, copy) NSArray<SGCLDriveItem *> *driveAlbumFolders;
@property(nonatomic, copy) NSDictionary<NSString *, SGCLDriveItem *> *driveAlbumFoldersByName;
@property(nonatomic, strong) UITableView *table;
@property(nonatomic, strong) UISearchBar *search;
@property(nonatomic, strong) UISegmentedControl *modeControl;
@property(nonatomic, strong) UIActivityIndicatorView *spinner;
@property(nonatomic) NSUInteger requestGeneration;
@property(nonatomic) NSUInteger searchGeneration;
@property(nonatomic) BOOL showingDownloads;
@property(nonatomic) BOOL showingAlbums;
@property(nonatomic) BOOL usingFilen;
@property(nonatomic, copy) NSString *selectedAlbum;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSArray<SGCLDriveItem *> *> *albumDownloadItemsByName;
@end

@implementation SGCLBrowserController

- (instancetype)init {
    if ((self = [super init])) {
        _items = @[];
        _sectionTitles = @[];
        _sectionRows = @[];
        _variantsByIdentifier = @{};
        _albumFolderNames = @[];
        _albumTrackCounts = @{};
        _driveAlbumFolders = @[];
        _driveAlbumFoldersByName = @{};
        _albumDownloadItemsByName = [NSMutableDictionary dictionary];
        _folderName = @"My Drive";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = self.folderName ?: @"Google Drive";
    [SGCLFilenClient.shared restoreSession];
    [self updateNavigationButton];
    self.search = [[UISearchBar alloc] initWithFrame:CGRectZero];
    self.search.placeholder = @"Search Drive files and folders";
    self.search.showsCancelButton = NO;
    self.search.delegate = self;
    self.search.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.modeControl = [[UISegmentedControl alloc] initWithItems:@[@"Drive", @"Downloaded", @"Albums", @"Filen"]];
    self.modeControl.selectedSegmentIndex = 0;
    [self.modeControl addTarget:self action:@selector(modeChanged:) forControlEvents:UIControlEventValueChanged];
    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.rowHeight = 82;
    self.table.estimatedRowHeight = 82;
    self.table.translatesAutoresizingMaskIntoConstraints = NO;
    self.search.translatesAutoresizingMaskIntoConstraints = NO;
    self.modeControl.translatesAutoresizingMaskIntoConstraints = NO;
    self.search.placeholder = @"Search Drive files and folders";
    self.modeControl.accessibilityLabel = @"CloudLocal browser source";
    [self.view addSubview:self.modeControl];
    [self.view addSubview:self.search];
    [self.view addSubview:self.table];
    [NSLayoutConstraint activateConstraints:@[
        [self.modeControl.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:6],
        [self.modeControl.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [self.modeControl.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [self.modeControl.heightAnchor constraintEqualToConstant:32],
        [self.search.topAnchor constraintEqualToAnchor:self.modeControl.bottomAnchor constant:4],
        [self.search.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.search.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.table.topAnchor constraintEqualToAnchor:self.search.bottomAnchor],
        [self.table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.table.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.navigationItem.titleView = self.spinner;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(downloadChanged:) name:SGCLDownloadDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(downloadChanged:) name:SGCLAlbumsDidChangeNotification object:nil];
    if (SGCLDriveClient.shared.signedIn) [self loadItems];
    else [self showSignedOut];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)showSignedOut {
    self.items = @[];
    self.sectionTitles = @[];
    self.sectionRows = @[];
    self.variantsByIdentifier = @{};
    [self.table reloadData];
    [self.spinner stopAnimating];
    self.navigationItem.titleView = nil;
    self.title = self.usingFilen ? @"Filen" : @"Google Drive";
    self.table.backgroundView = nil;
    UILabel *label = [UILabel new];
    label.text = self.usingFilen ? @"Sign in to browse your Filen storage." : @"Sign in to browse your Google Drive.";
    label.textColor = UIColor.secondaryLabelColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    self.table.backgroundView = label;
}

- (void)authAction {
    if (self.usingFilen) {
        if (SGCLFilenClient.shared.signedIn) { [SGCLFilenClient.shared signOut]; [self updateNavigationButton]; [self loadItems]; }
        else [self signInFilen];
        return;
    }
    if (SGCLDriveClient.shared.signedIn) {
        [SGCLDriveClient.shared signOut];
        [self updateNavigationButton];
        if (self.showingDownloads || self.showingAlbums) [self loadItems];
        else [self showSignedOut];
        return;
    }
    [self signIn];
}

- (void)signInFilen {
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Sign in to Filen" message:@"Your password is used locally to derive Filen encryption keys. It is not stored; the API token and master keys are kept in the iOS Keychain." preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"Email"; field.keyboardType = UIKeyboardTypeEmailAddress; field.autocapitalizationType = UITextAutocapitalizationTypeNone; }];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"Password"; field.secureTextEntry = YES; }];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"2FA code (if enabled)"; field.keyboardType = UIKeyboardTypeNumberPad; }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Sign in" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        self.navigationItem.rightBarButtonItem.enabled = NO;
        [SGCLFilenClient.shared signIn:prompt.textFields[0].text ?: @"" password:prompt.textFields[1].text ?: @"" twoFactorCode:prompt.textFields[2].text ?: @"" completion:^(NSError *error) {
            self.navigationItem.rightBarButtonItem.enabled = YES; [self updateNavigationButton];
            if (error) { [self showError:error]; return; }
            self.folderID = nil; self.folderName = @"Filen"; self.query = nil; self.search.text = @""; [self loadItems];
        }];
    }]];
    [self presentViewController:prompt animated:YES completion:nil];
}

- (void)signIn {
    self.navigationItem.rightBarButtonItem.enabled = NO;
    [SGCLDriveClient.shared signInWithCompletion:^(NSError *error) {
        self.navigationItem.rightBarButtonItem.enabled = YES;
        self.navigationItem.rightBarButtonItem.title = SGCLDriveClient.shared.signedIn ? @"Sign out" : @"Sign in";
        if (error) { [self showError:error]; return; }
        self.showingDownloads = NO;
        self.showingAlbums = NO;
        self.selectedAlbum = nil;
        self.modeControl.selectedSegmentIndex = 0;
        [self updateNavigationButton];
        self.usingFilen = NO;
        self.search.placeholder = @"Search Drive files and folders";
        self.folderID = nil;
        self.folderName = @"My Drive";
        self.query = nil;
        self.search.text = @"";
        [self loadItems];
    }];
}

- (void)loadItems {
    NSUInteger generation = ++self.requestGeneration;
    if (self.showingDownloads || self.showingAlbums) {
        [self.spinner stopAnimating];
        self.navigationItem.titleView = nil;
        self.title = self.showingAlbums ? @"Albums" : (self.selectedAlbum ? (self.selectedAlbum.length ? self.selectedAlbum : @"No Album") : @"Downloaded");
        NSArray<SGCLDriveItem *> *results = [SGCLDownloadManager.shared downloadedItems];
        NSMutableSet<NSString *> *downloadedIDs = [NSMutableSet set];
        for (SGCLDriveItem *downloaded in results) if (downloaded.identifier.length) [downloadedIDs addObject:downloaded.identifier];
        [SGCLAlbums.shared pruneKeepingIdentifiers:downloadedIDs];
        if (self.showingAlbums) {
            if (self.usingFilen) {
                if (!SGCLFilenClient.shared.signedIn) { self.driveAlbumFolders = @[]; [self showAlbumFolders:results driveFolders:@[]]; return; }
                [self.spinner startAnimating]; self.navigationItem.titleView = self.spinner;
                [SGCLFilenClient.shared listRoot:^(NSArray<SGCLDriveItem *> *items, NSError *error) {
                    if (generation != self.requestGeneration) return;
                    [self.spinner stopAnimating]; self.navigationItem.titleView = nil;
                    if (error) { self.driveAlbumFolders = @[]; [self showAlbumFolders:results driveFolders:@[]]; [self showError:error]; return; }
                    NSMutableArray *folders = [NSMutableArray array];
                    for (SGCLDriveItem *item in items) if (item.isFolder) [folders addObject:item];
                    self.driveAlbumFolders = folders; [self showAlbumFolders:results driveFolders:folders];
                }];
                return;
            }
            if (!SGCLDriveClient.shared.signedIn) {
                self.driveAlbumFolders = @[];
                [self showAlbumFolders:results driveFolders:@[]];
                return;
            }
            [self.spinner startAnimating];
            self.navigationItem.titleView = self.spinner;
            [SGCLDriveClient.shared listFolder:nil query:nil completion:^(NSArray<SGCLDriveItem *> *items, NSError *error) {
                if (generation != self.requestGeneration) return;
                [self.spinner stopAnimating];
                self.navigationItem.titleView = nil;
                if (error) {
                    self.driveAlbumFolders = @[];
                    [self showAlbumFolders:results driveFolders:@[]];
                    [self showError:error];
                    return;
                }
                NSMutableArray<SGCLDriveItem *> *folders = [NSMutableArray array];
                for (SGCLDriveItem *item in items) if (item.isFolder) [folders addObject:item];
                self.driveAlbumFolders = folders;
                [self showAlbumFolders:results driveFolders:folders];
            }];
            return;
        }
        if (self.query.length) {
            NSString *needle = self.query.lowercaseString;
            results = [results filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGCLDriveItem *item, NSDictionary *bindings) {
                return [item.name.lowercaseString containsString:needle];
            }]];
        }
        if (self.selectedAlbum) {
            NSString *selectedAlbum = self.selectedAlbum;
            results = [results filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGCLDriveItem *item, NSDictionary *bindings) {
                NSString *album = [SGCLAlbums.shared albumForIdentifier:item.identifier];
                return selectedAlbum.length ? [album isEqualToString:selectedAlbum] : album == nil;
            }]];
        }
        [self showItems:results emptyMessage:(self.query.length ? @"No downloaded songs match your search." : @"Downloaded songs will appear here.")];
        return;
    }
    if (self.usingFilen) {
        if (!SGCLFilenClient.shared.signedIn) { [self showSignedOut]; return; }
        [self.spinner startAnimating]; self.navigationItem.titleView = self.spinner;
        void (^loaded)(NSArray<SGCLDriveItem *> *, NSError *) = ^(NSArray<SGCLDriveItem *> *items, NSError *error) {
            if (generation != self.requestGeneration) return;
            [self.spinner stopAnimating]; self.navigationItem.titleView = nil;
            if (error) { [self showError:error]; return; }
            [self showItems:items ?: @[] emptyMessage:@"This Filen folder is empty."];
        };
        if (self.folderID.length) [SGCLFilenClient.shared listFolder:self.folderID completion:loaded];
        else [SGCLFilenClient.shared listRoot:loaded];
        return;
    }
    if (!SGCLDriveClient.shared.signedIn) {
        [self showSignedOut];
        return;
    }
    [self.spinner startAnimating];
    self.navigationItem.titleView = self.spinner;
    [SGCLDriveClient.shared listFolder:self.folderID query:self.query completion:^(NSArray<SGCLDriveItem *> *items, NSError *error) {
        if (generation != self.requestGeneration) return; // Ignore an older response after a newer search.
        [self.spinner stopAnimating];
        self.navigationItem.titleView = nil;
        self.title = self.folderName ?: @"Google Drive";
        if (error) { [self showError:error]; return; }
        NSArray<SGCLDriveItem *> *results = items ?: @[];
        if (self.query.length) {
            NSString *needle = self.query.lowercaseString;
            results = [results sortedArrayUsingComparator:^NSComparisonResult(SGCLDriveItem *a, SGCLDriveItem *b) {
                NSString *an = a.name.lowercaseString ?: @"";
                NSString *bn = b.name.lowercaseString ?: @"";
                NSInteger ar = [an isEqualToString:needle] ? 0 : ([an hasPrefix:needle] ? 1 : ([an containsString:needle] ? 2 : 3));
                NSInteger br = [bn isEqualToString:needle] ? 0 : ([bn hasPrefix:needle] ? 1 : ([bn containsString:needle] ? 2 : 3));
                if (ar != br) return ar < br ? NSOrderedAscending : NSOrderedDescending;
                return [an compare:bn options:NSNumericSearch];
            }];
        }
        [self showItems:results emptyMessage:(self.query.length ? [NSString stringWithFormat:@"No matches for “%@”", self.query] : @"This folder is empty.")];
    }];
}

- (void)showAlbumFolders:(NSArray<SGCLDriveItem *> *)downloads driveFolders:(NSArray<SGCLDriveItem *> *)driveFolders {
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    for (SGCLDriveItem *item in downloads) {
        NSString *album = [SGCLAlbums.shared albumForIdentifier:item.identifier] ?: @"";
        counts[album] = @([counts[album] unsignedIntegerValue] + 1);
    }

    NSString *needle = self.query.lowercaseString;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableDictionary<NSString *, SGCLDriveItem *> *driveByName = [NSMutableDictionary dictionary];
    for (NSString *album in [SGCLAlbums.shared albumNames]) {
        if (!needle.length || [album.lowercaseString containsString:needle]) [names addObject:album];
    }
    // Every folder directly under Google Drive's root represents an album.
    // Keep its Drive ID so selecting it imports the complete folder, not just its name.
    for (SGCLDriveItem *folder in driveFolders) {
        if (!folder.isFolder || !folder.name.length) continue;
        NSString *key = folder.name.lowercaseString;
        driveByName[key] = folder;
        BOOL alreadyListed = NO;
        for (NSString *existing in names) {
            if ([existing caseInsensitiveCompare:folder.name] == NSOrderedSame) {
                alreadyListed = YES;
                break;
            }
        }
        if (!alreadyListed && (!needle.length || [folder.name.lowercaseString containsString:needle])) {
            [names addObject:folder.name];
        }
    }
    if ([counts[@""] unsignedIntegerValue] &&
        (!needle.length || [@"no album" containsString:needle] || [@"unsorted" containsString:needle])) {
        [names addObject:@""];
    }
    [names sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    self.albumFolderNames = names;
    self.albumTrackCounts = counts;
    self.driveAlbumFoldersByName = driveByName;
    self.items = @[];
    self.sectionTitles = @[];
    self.sectionRows = @[];
    self.variantsByIdentifier = @{};
    self.table.backgroundView = nil;
    if (!names.count) {
        UILabel *empty = [UILabel new];
        empty.text = self.query.length ? @"No albums match your search." : [NSString stringWithFormat:@"No album folders found in %@. Create a folder in your cloud storage or use New Album.", self.usingFilen ? @"Filen" : @"Google Drive"];
        empty.textColor = UIColor.secondaryLabelColor;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.numberOfLines = 0;
        self.table.backgroundView = empty;
    }
    [self.table reloadData];
}
- (void)updateNavigationButton {
    if (self.showingAlbums) {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"New Album"
            style:UIBarButtonItemStylePlain target:self action:@selector(createAlbumAction)];
    } else {
        BOOL signedIn = self.usingFilen ? SGCLFilenClient.shared.signedIn : SGCLDriveClient.shared.signedIn;
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:(signedIn ? @"Sign out" : @"Sign in")
            style:UIBarButtonItemStylePlain target:self action:@selector(authAction)];
    }
}

- (void)createAlbumAction {
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"New Album" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Album name";
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Create" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [SGCLAlbums.shared createAlbumNamed:prompt.textFields.firstObject.text];
        if (!name) {
            [self showError:[NSError errorWithDomain:@"SGCLAlbumsError" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Enter an album name to create an album."}]];
            return;
        }
        [self loadItems];
    }]];
    [self presentViewController:prompt animated:YES completion:nil];
}

- (void)showItems:(NSArray<SGCLDriveItem *> *)results emptyMessage:(NSString *)emptyMessage {
    NSMutableArray<SGCLDriveItem *> *visible = [NSMutableArray array];
    NSMutableSet<NSString *> *seenIdentifiers = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSMutableArray<SGCLDriveItem *> *> *groups = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSArray<SGCLDriveItem *> *> *variants = [NSMutableDictionary dictionary];
    for (SGCLDriveItem *item in results) {
        if (item.identifier.length && [seenIdentifiers containsObject:item.identifier]) continue;
        if (item.identifier.length) [seenIdentifiers addObject:item.identifier];
        if (self.showingDownloads || item.isFolder || !item.isAudio) {
            [visible addObject:item];
            continue;
        }
        NSString *baseName = [item.name stringByDeletingPathExtension];
        NSString *key = [[baseName stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:NSLocale.currentLocale] lowercaseString];
        if (!key.length) key = item.identifier ?: item.name.lowercaseString;
        NSMutableArray<SGCLDriveItem *> *group = groups[key];
        if (group) {
            [group addObject:item];
        } else {
            group = [NSMutableArray arrayWithObject:item];
            groups[key] = group;
            [visible addObject:item];
        }
    }
    for (NSArray<SGCLDriveItem *> *group in groups.allValues) {
        if (group.count > 1) variants[group.firstObject.identifier] = [group copy];
    }
    self.items = visible;
    self.variantsByIdentifier = variants;
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSArray<SGCLDriveItem *> *> *rows = [NSMutableArray array];
    if (self.showingDownloads && visible.count) {
        NSMutableDictionary<NSString *, NSMutableArray<SGCLDriveItem *> *> *byAlbum = [NSMutableDictionary dictionary];
        NSMutableArray<SGCLDriveItem *> *loose = [NSMutableArray array];
        for (SGCLDriveItem *track in visible) {
            NSString *album = [SGCLAlbums.shared albumForIdentifier:track.identifier];
            if (!album) { [loose addObject:track]; continue; }
            NSMutableArray<SGCLDriveItem *> *group = byAlbum[album];
            if (!group) { group = [NSMutableArray array]; byAlbum[album] = group; }
            [group addObject:track];
        }
        BOOL hasAlbums = byAlbum.count > 0 || (!self.query.length && [SGCLAlbums.shared albumNames].count > 0);
        for (NSString *album in [SGCLAlbums.shared albumNames]) {
            NSArray<SGCLDriveItem *> *group = byAlbum[album];
            if (!group && self.query.length) continue;
            [titles addObject:album];
            [rows addObject:group ?: @[]];
        }
        if (loose.count) {
            [titles addObject:(hasAlbums ? @"No Album" : @"")];
            [rows addObject:loose];
        }
    } else if (visible.count) {
        [titles addObject:@""];
        [rows addObject:visible];
    }
    self.sectionTitles = titles;
    self.sectionRows = rows;
    if (!visible.count) {
        UILabel *empty = [UILabel new];
        empty.text = emptyMessage;
        empty.textColor = UIColor.secondaryLabelColor;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.numberOfLines = 0;
        self.table.backgroundView = empty;
    } else {
        self.table.backgroundView = nil;
    }
    [self.table reloadData];
}

- (void)modeChanged:(UISegmentedControl *)sender {
    BOOL previousProviderWasFilen = self.usingFilen;
    if (sender.selectedSegmentIndex == 0) self.usingFilen = NO;
    else if (sender.selectedSegmentIndex == 3) self.usingFilen = YES;
    if (previousProviderWasFilen != self.usingFilen) {
        self.folderID = nil;
        self.folderName = self.usingFilen ? @"Filen" : @"My Drive";
        self.query = nil;
        self.search.text = @"";
    }
    self.showingDownloads = sender.selectedSegmentIndex == 1;
    self.showingAlbums = sender.selectedSegmentIndex == 2;
    self.selectedAlbum = nil;
    self.search.placeholder = self.showingAlbums ? @"Search albums" : (self.showingDownloads ? @"Search downloaded songs" : (self.usingFilen ? @"Search Filen files and folders" : @"Search Drive files and folders"));
    self.title = self.showingAlbums ? @"Albums" : (self.showingDownloads ? @"Downloaded" : (self.folderName ?: @"My Drive"));
    [self updateNavigationButton];
    [self loadItems];
}

- (void)showError:(NSError *)error {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"CloudLocal" message:error.localizedDescription ?: @"An unexpected error occurred." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)loadEmbeddedArtworkForItem:(SGCLDriveItem *)item cell:(SGCLDriveCell *)cell {
    NSString *fileID = item.targetIdentifier.length ? item.targetIdentifier : item.identifier;
    NSURLComponents *components = [NSURLComponents componentsWithString:[@"https://www.googleapis.com/drive/v3/files/" stringByAppendingString:fileID]];
    components.queryItems = @[[NSURLQueryItem queryItemWithName:@"alt" value:@"media"], [NSURLQueryItem queryItemWithName:@"supportsAllDrives" value:@"true"]];
    NSString *representedID = [item.identifier copy];
    __weak SGCLDriveCell *weakCell = cell;
    [SGCLDriveClient.shared authorizedRequestForURL:components.URL completion:^(NSMutableURLRequest *request, NSError *requestError) {
        if (requestError || !request) return;
        NSURLSessionDownloadTask *task = [NSURLSession.sharedSession downloadTaskWithRequest:request completionHandler:^(NSURL *location, NSURLResponse *response, NSError *downloadError) {
            NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
            if (downloadError || !location || !http || http.statusCode < 200 || http.statusCode >= 300) {
                if (location) [NSFileManager.defaultManager removeItemAtURL:location error:nil];
                return;
            }
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:location options:nil];
            UIImage *artwork = nil;
            for (AVMetadataItem *metadata in asset.commonMetadata) {
                if (![metadata.commonKey isEqualToString:AVMetadataCommonKeyArtwork]) continue;
                NSData *data = metadata.dataValue;
                if (data.length) artwork = [UIImage imageWithData:data];
                if (artwork) break;
            }
            [NSFileManager.defaultManager removeItemAtURL:location error:nil];
            if (!artwork) return;
            [SGCLArtworkCache() setObject:artwork forKey:representedID];
            dispatch_async(dispatch_get_main_queue(), ^{
                SGCLDriveCell *current = weakCell;
                if ([current.representedIdentifier isEqualToString:representedID]) current.coverView.image = artwork;
            });
        }];
        [task resume];
    }];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (self.showingAlbums) return 1;
    return self.sectionRows.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.showingAlbums) return section == 0 ? self.albumFolderNames.count : 0;
    return section < (NSInteger)self.sectionRows.count ? self.sectionRows[section].count : 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.showingAlbums) return nil;
    NSString *title = section < (NSInteger)self.sectionTitles.count ? self.sectionTitles[section] : nil;
    return title.length ? title : nil;
}

- (SGCLDriveItem *)itemAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= (NSInteger)self.sectionRows.count) return nil;
    NSArray<SGCLDriveItem *> *rows = self.sectionRows[indexPath.section];
    return indexPath.row < (NSInteger)rows.count ? rows[indexPath.row] : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuse = @"CloudLocalDriveItem";
    SGCLDriveCell *cell = [tableView dequeueReusableCellWithIdentifier:reuse];
    if (!cell) cell = [[SGCLDriveCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuse];
    cell.infoButton.hidden = YES;
    if (self.showingAlbums) {
        NSString *album = self.albumFolderNames[indexPath.row];
        NSUInteger count = [self.albumTrackCounts[album] unsignedIntegerValue];
        SGCLDriveItem *driveFolder = self.driveAlbumFoldersByName[album.lowercaseString];
        cell.representedIdentifier = album;
        cell.representedFolderID = driveFolder.identifier;
        cell.infoButton.hidden = !(driveFolder && !self.usingFilen);
        [cell.infoButton removeTarget:nil action:NULL forControlEvents:UIControlEventTouchUpInside];
        [cell.infoButton addTarget:self action:@selector(albumInfoTapped:) forControlEvents:UIControlEventTouchUpInside];
        cell.nameLabel.text = album.length ? album : @"No Album";
        BOOL active = [SGCLDownloadManager.shared isAlbumActive:album];
        if (driveFolder) {
            NSArray<SGCLDriveItem *> *batch = self.albumDownloadItemsByName[album.lowercaseString];
            NSUInteger finished = 0; double fraction = 0;
            for (SGCLDriveItem *track in batch) {
                SGCLDownloadStatus *status = [SGCLDownloadManager.shared statusForItem:track];
                if (status.state == SGCLDownloadDone) { finished++; fraction += 1.0; }
                else if (status.state == SGCLDownloadRunning && status.progress >= 0) fraction += MIN(1.0, status.progress);
            }
            BOOL downloading = batch.count && finished < batch.count;
            NSInteger percent = batch.count ? (NSInteger)floor((fraction / batch.count) * 100.0) : 0;
            cell.detailLabel.text = downloading
                ? [NSString stringWithFormat:@"Downloading · %lu/%lu tracks · %ld%%", (unsigned long)finished, (unsigned long)batch.count, (long)percent]
                : (count ? [NSString stringWithFormat:@"%lu downloaded %@ · %@", (unsigned long)count, count == 1 ? @"song" : @"songs", active ? @"Active" : @"Inactive"]
                         : [NSString stringWithFormat:@"%@ album · %@", self.usingFilen ? @"Filen" : @"Google Drive", active ? @"tap to download" : @"Inactive · tap to download"]);
            cell.coverView.image = [UIImage systemImageNamed:@"folder.fill"];
        } else {
            cell.detailLabel.text = [NSString stringWithFormat:@"%lu %@ · %@", (unsigned long)count, count == 1 ? @"song" : @"songs", active ? @"Active in Spotify" : @"Inactive"];
            cell.coverView.image = [UIImage systemImageNamed:@"rectangle.stack.fill"];
        }
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    SGCLDriveItem *item = [self itemAtIndexPath:indexPath];
    if (!item) return cell;
    cell.detailLabel.textColor = UIColor.secondaryLabelColor;
    cell.representedIdentifier = item.identifier;
    NSArray<SGCLDriveItem *> *variants = self.variantsByIdentifier[item.identifier];
    cell.nameLabel.text = variants.count > 1 ? [item.name stringByDeletingPathExtension] : (item.name ?: @"Untitled");
    cell.coverView.image = [UIImage systemImageNamed:(item.isFolder ? @"folder.fill" : @"music.note")];
    cell.accessoryType = item.isFolder ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    if (item.isFolder) {
        cell.detailLabel.text = @"Folder";
    } else if (variants.count > 1) {
        NSMutableOrderedSet<NSString *> *extensions = [NSMutableOrderedSet orderedSet];
        for (SGCLDriveItem *variant in variants) {
            NSString *extension = variant.name.pathExtension.uppercaseString;
            if (extension.length) [extensions addObject:extension];
        }
        cell.detailLabel.text = [NSString stringWithFormat:@"%lu versions · %@", (unsigned long)variants.count,
            extensions.count ? [extensions.array componentsJoinedByString:@", "] : @"Audio"];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        SGCLDownloadStatus *status = [SGCLDownloadManager.shared statusForItem:item];
        if (status.state == SGCLDownloadRunning) {
            cell.detailLabel.text = status.message.length ? status.message : (status.progress >= 0 ? [NSString stringWithFormat:@"Downloading… %.0f%%", status.progress * 100] : @"Downloading…");
        } else if (status.state == SGCLDownloadDone) {
            cell.detailLabel.text = [SGCLDownloadManager.shared canRemoveDownloadedItem:item] ? @"In Spotify Local Files · auto-removes after 5 days" : @"Available in Spotify Local Files";
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
        } else if (status.state == SGCLDownloadFailed) {
            cell.detailLabel.text = status.message.length ? [NSString stringWithFormat:@"Download failed · %@", status.message] : @"Download failed · Tap to retry";
            cell.detailLabel.textColor = UIColor.systemRedColor;
        } else {
            cell.detailLabel.text = item.size > 0 ? [NSByteCountFormatter stringFromByteCount:item.size countStyle:NSByteCountFormatterCountStyleFile] : @"Audio file";
        }
    }
    UIImage *cached = [SGCLArtworkCache() objectForKey:item.identifier];
    if (cached) {
        cell.coverView.image = cached;
    } else if (!item.isFolder && item.thumbnailURL.length && ![item isKindOfClass:SGCLFilenItem.class]) {
        NSURL *url = [NSURL URLWithString:item.thumbnailURL];
        if (url) {
            __weak SGCLDriveCell *weakCell = cell;
            NSString *representedID = [item.identifier copy];
            [SGCLDriveClient.shared authorizedRequestForURL:url completion:^(NSMutableURLRequest *request, NSError *error) {
                if (error || !request) { [self loadEmbeddedArtworkForItem:item cell:weakCell]; return; }
                [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *downloadError) {
                    UIImage *artwork = (!downloadError && data.length) ? [UIImage imageWithData:data] : nil;
                    if (artwork) {
                        [SGCLArtworkCache() setObject:artwork forKey:representedID];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            SGCLDriveCell *current = weakCell;
                            if ([current.representedIdentifier isEqualToString:representedID]) current.coverView.image = artwork;
                        });
                    } else {
                        dispatch_async(dispatch_get_main_queue(), ^{ [self loadEmbeddedArtworkForItem:item cell:weakCell]; });
                    }
                }] resume];
            }];
        } else {
            [self loadEmbeddedArtworkForItem:item cell:cell];
        }
    } else if (!item.isFolder) {
        [self loadEmbeddedArtworkForItem:item cell:cell];
    }
    return cell;
}
- (void)collectAudioItemsInFolder:(NSString *)folderID
                         visited:(NSMutableSet<NSString *> *)visited
                           depth:(NSUInteger)depth
                      completion:(void (^)(NSArray<SGCLDriveItem *> *items, NSError *error))completion {
    if (!folderID.length || [visited containsObject:folderID]) {
        completion(@[], nil);
        return;
    }
    if (depth >= 32) {
        completion(nil, [NSError errorWithDomain:@"SGCLDriveAlbumImport" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"This album contains too many nested folder levels to scan safely."}]);
        return;
    }
    [visited addObject:folderID];
    void (^received)(NSArray<SGCLDriveItem *> *, NSError *) = ^(NSArray<SGCLDriveItem *> *items, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        NSMutableArray<SGCLDriveItem *> *audio = [NSMutableArray array];
        NSMutableArray<SGCLDriveItem *> *folders = [NSMutableArray array];
        for (SGCLDriveItem *item in items) {
            if (item.isFolder) [folders addObject:item];
            else if (item.isAudio && item.identifier.length) [audio addObject:item];
        }
        if (!folders.count) {
            completion(audio, nil);
            return;
        }
        dispatch_group_t group = dispatch_group_create();
        NSMutableArray<SGCLDriveItem *> *allAudio = [audio mutableCopy];
        __block NSError *firstError = nil;
        for (SGCLDriveItem *child in folders) {
            NSString *childID = child.targetIdentifier.length ? child.targetIdentifier : child.identifier;
            if (!childID.length || [visited containsObject:childID]) continue;
            dispatch_group_enter(group);
            [self collectAudioItemsInFolder:childID visited:visited depth:depth + 1 completion:^(NSArray<SGCLDriveItem *> *nested, NSError *nestedError) {
                if (nested.count) [allAudio addObjectsFromArray:nested];
                if (nestedError && !firstError) firstError = nestedError;
                dispatch_group_leave(group);
            }];
        }
        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            completion(firstError ? nil : allAudio, firstError);
        });
    };
    if (self.usingFilen) [SGCLFilenClient.shared listFolder:folderID completion:received];
    else [SGCLDriveClient.shared listFolder:folderID query:nil completion:received];
}

- (void)albumInfoTapped:(UIButton *)sender {
    SGCLDriveCell *cell = (SGCLDriveCell *)sender.superview.superview;
    NSString *album = cell.representedIdentifier;
    NSString *folderID = cell.representedFolderID;
    if (!folderID.length || self.usingFilen) return;
    sender.enabled = NO;
    [SGCLDriveClient.shared loadHistoryForFolder:folderID completion:^(NSString *markdown, NSError *error) {
        sender.enabled = YES;
        if (error) { [self showError:error]; return; }
        SGCLHistoryViewController *content = [SGCLHistoryViewController new];
        content.historyMarkdown = markdown.length ? markdown : @"No history.md was found in this Drive album folder.";
        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:content];
        content.title = album.length ? album : @"Album Information";
        navigation.modalPresentationStyle = UIModalPresentationPageSheet;
        [self presentViewController:navigation animated:YES completion:nil];
    }];
}

- (void)openDownloadedAlbum:(NSString *)album {
    self.selectedAlbum = album;
    self.showingAlbums = NO;
    self.showingDownloads = YES;
    self.modeControl.selectedSegmentIndex = 1;
    self.query = nil;
    self.search.text = @"";
    self.search.placeholder = @"Search downloaded songs";
    [self updateNavigationButton];
    [self loadItems];
}

- (void)confirmDownloadDriveAlbum:(SGCLDriveItem *)folder {
    NSString *albumName = folder.name ?: @"";
    UIAlertController *choice = [UIAlertController alertControllerWithTitle:albumName
        message:[NSString stringWithFormat:@"Download every audio file in this %@ folder, including nested folders, and group the tracks under this album in CloudLocal?", self.usingFilen ? @"Filen" : @"Google Drive"]
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [choice addAction:[UIAlertAction actionWithTitle:@"Download Album" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *album = [SGCLAlbums.shared createAlbumNamed:albumName];
        if (!album.length) {
            [weakSelf showError:[NSError errorWithDomain:@"SGCLDriveAlbumImport" code:2
                userInfo:@{NSLocalizedDescriptionKey:@"Could not create a CloudLocal album with this folder name."}]];
            return;
        }
        [weakSelf.spinner startAnimating];
        weakSelf.navigationItem.titleView = weakSelf.spinner;
        NSMutableSet<NSString *> *visited = [NSMutableSet set];
        NSString *folderID = folder.targetIdentifier.length ? folder.targetIdentifier : folder.identifier;
        [weakSelf collectAudioItemsInFolder:folderID visited:visited depth:0 completion:^(NSArray<SGCLDriveItem *> *items, NSError *error) {
            [weakSelf.spinner stopAnimating];
            weakSelf.navigationItem.titleView = nil;
            if (error) {
                [weakSelf showError:error];
                return;
            }
            if (!items.count) {
                [weakSelf showError:[NSError errorWithDomain:@"SGCLDriveAlbumImport" code:3
                    userInfo:@{NSLocalizedDescriptionKey:@"No audio files were found in this Drive album folder."}]];
                return;
            }
            NSUInteger queued = 0, alreadyManaged = 0, skippedUnmanaged = 0;
            NSMutableSet<NSString *> *seen = [NSMutableSet set];
            for (SGCLDriveItem *track in items) {
                if (!track.identifier.length || [seen containsObject:track.identifier]) continue;
                [seen addObject:track.identifier];
                SGCLDownloadStatus *status = [SGCLDownloadManager.shared statusForItem:track];
                if ([SGCLDownloadManager.shared canRemoveDownloadedItem:track]) {
                    [SGCLAlbums.shared assignIdentifier:track.identifier toAlbum:album];
                    alreadyManaged++;
                } else if (status.state == SGCLDownloadDone) {
                    // A same-named or otherwise unmanaged Local Files item must never be overwritten.
                    skippedUnmanaged++;
                } else {
                    [SGCLAlbums.shared setPendingAlbum:album forItem:track];
                    [SGCLDownloadManager.shared download:track];
                    queued++;
                }
            }
            [weakSelf showAlbumFolders:[SGCLDownloadManager.shared downloadedItems]
                          driveFolders:weakSelf.driveAlbumFolders ?: @[]];
            NSString *message = [NSString stringWithFormat:
                @"%lu track(s) queued for download.\n%lu already downloaded tracks were added to this album.\n%lu existing unmanaged Local Files item(s) were left untouched.",
                (unsigned long)queued, (unsigned long)alreadyManaged, (unsigned long)skippedUnmanaged];
            UIAlertController *result = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"“%@” added to Albums", album]
                message:message preferredStyle:UIAlertControllerStyleAlert];
            [result addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [weakSelf presentViewController:result animated:YES completion:nil];
        }];
    }]];
    if ([self.albumTrackCounts[albumName] unsignedIntegerValue] > 0) {
        [choice addAction:[UIAlertAction actionWithTitle:@"View Downloaded Songs" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [weakSelf openDownloadedAlbum:albumName];
        }]];
    }
    [choice addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = choice.popoverPresentationController;
    if (popover) {
        NSIndexPath *indexPath = [NSIndexPath indexPathForRow:[self.albumFolderNames indexOfObject:albumName] inSection:0];
        UITableViewCell *cell = [self.table cellForRowAtIndexPath:indexPath];
        popover.sourceView = cell ?: self.view;
        popover.sourceRect = cell ? cell.bounds : self.view.bounds;
    }
    [self presentViewController:choice animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.showingAlbums) {
        NSString *album = self.albumFolderNames[indexPath.row];
        SGCLDriveItem *driveFolder = self.driveAlbumFoldersByName[album.lowercaseString];
        if (driveFolder) {
            [self confirmDownloadDriveAlbum:driveFolder];
        } else {
            [self openDownloadedAlbum:album];
        }
        return;
    }
    SGCLDriveItem *item = [self itemAtIndexPath:indexPath];
    if (!item) return;
    if (item.isFolder) {
        SGCLBrowserController *next = [SGCLBrowserController new];
        next.folderID = item.targetIdentifier.length ? item.targetIdentifier : item.identifier;
        next.folderName = item.name;
        next.usingFilen = self.usingFilen;
        [self.navigationController pushViewController:next animated:YES];
        // viewDidLoad starts the request once the pushed controller is on screen.
        return;
    }
    NSArray<SGCLDriveItem *> *variants = self.variantsByIdentifier[item.identifier];
    if (variants.count > 1) {
        UIAlertController *picker = [UIAlertController alertControllerWithTitle:[item.name stringByDeletingPathExtension]
            message:@"Choose a version to download." preferredStyle:UIAlertControllerStyleActionSheet];
        for (SGCLDriveItem *variant in variants) {
            NSString *size = variant.size > 0 ? [NSByteCountFormatter stringFromByteCount:variant.size countStyle:NSByteCountFormatterCountStyleFile] : nil;
            NSString *title = size.length ? [NSString stringWithFormat:@"%@ · %@", variant.name, size] : variant.name;
            [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [SGCLDownloadManager.shared download:variant];
                [self.table reloadData];
            }]];
        }
        [picker addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        UIPopoverPresentationController *popover = picker.popoverPresentationController;
        if (popover) {
            popover.sourceView = [tableView cellForRowAtIndexPath:indexPath];
            popover.sourceRect = [tableView cellForRowAtIndexPath:indexPath].bounds;
        }
        [self presentViewController:picker animated:YES completion:nil];
        return;
    }
    SGCLDownloadStatus *status = [SGCLDownloadManager.shared statusForItem:item];
    if (status.state == SGCLDownloadDone) return;
    [SGCLDownloadManager.shared download:item];
    [self.table reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)removeDownloadedSongsForAlbum:(NSString *)album {
    if (!album.length) return;
    NSArray<SGCLDriveItem *> *items = [SGCLDownloadManager.shared downloadedItems];
    NSPredicate *belongs = [NSPredicate predicateWithBlock:^BOOL(SGCLDriveItem *item, NSDictionary *bindings) {
        return [[SGCLAlbums.shared albumForIdentifier:item.identifier] isEqualToString:album]
            && [SGCLDownloadManager.shared canRemoveDownloadedItem:item];
    }];
    NSArray<SGCLDriveItem *> *managedItems = [items filteredArrayUsingPredicate:belongs];
    if (!managedItems.count) return;

    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Remove downloaded songs?"
        message:[NSString stringWithFormat:@"Remove all %lu downloaded %@ from “%@”? This only removes files managed by CloudLocal.",
                 (unsigned long)managedItems.count, managedItems.count == 1 ? @"song" : @"songs", album]
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Remove Songs" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        __block NSError *firstError = nil;
        // removeDownloadedItem completes synchronously after its managed file operations.
        for (SGCLDriveItem *item in managedItems) {
            [SGCLDownloadManager.shared removeDownloadedItem:item completion:^(NSError *error) {
                if (error && !firstError) firstError = error;
            }];
            if (firstError) break;
        }
        if (firstError) [self showError:firstError];
        [self loadItems];
    }]];
    UIPopoverPresentationController *popover = confirm.popoverPresentationController;
    if (popover) { popover.sourceView = self.view; popover.sourceRect = self.view.bounds; }
    [self presentViewController:confirm animated:YES completion:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.showingAlbums) {
        NSString *album = self.albumFolderNames[indexPath.row];
        if (!album.length) return nil;
        __weak typeof(self) weakSelf = self;
        BOOL hasDriveFolder = self.driveAlbumFoldersByName[album.lowercaseString] != nil;
        NSUInteger trackCount = [self.albumTrackCounts[album] unsignedIntegerValue];
        BOOL active = [SGCLDownloadManager.shared isAlbumActive:album];
        UIContextualAction *toggle = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:(active ? @"Deactivate" : @"Activate") handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
            NSString *storedAlbum = [SGCLAlbums.shared createAlbumNamed:album];
            NSError *error = storedAlbum.length ? [SGCLDownloadManager.shared setAlbum:storedAlbum active:!active] :
                [NSError errorWithDomain:@"SGCLAlbumsError" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Could not create this album."}];
            if (error) [weakSelf showError:error];
            [weakSelf showAlbumFolders:[SGCLDownloadManager.shared downloadedItems] driveFolders:weakSelf.driveAlbumFolders ?: @[]];
            completionHandler(error == nil);
        }];
        toggle.backgroundColor = active ? UIColor.systemOrangeColor : UIColor.systemGreenColor;
        NSMutableArray<UIContextualAction *> *actions = [NSMutableArray array];
        if (trackCount) {
            UIContextualAction *removeSongs = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Remove Songs" handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
                [weakSelf removeDownloadedSongsForAlbum:album];
                completionHandler(YES);
            }];
            removeSongs.backgroundColor = UIColor.systemRedColor;
            [actions addObject:removeSongs];
        }
        [actions addObject:toggle];
        if (hasDriveFolder) return [UISwipeActionsConfiguration configurationWithActions:actions];
        UIContextualAction *removeAlbum = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Delete" handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
            NSError *restoreError = [SGCLDownloadManager.shared setAlbum:album active:YES];
            if (restoreError) {
                [weakSelf showError:restoreError];
                completionHandler(NO);
                return;
            }
            [SGCLAlbums.shared deleteAlbumNamed:album];
            [weakSelf showAlbumFolders:[SGCLDownloadManager.shared downloadedItems] driveFolders:weakSelf.driveAlbumFolders ?: @[]];
            completionHandler(YES);
        }];
        [actions insertObject:removeAlbum atIndex:0];
        return [UISwipeActionsConfiguration configurationWithActions:actions];
    }
    SGCLDriveItem *item = [self itemAtIndexPath:indexPath];
    if (!item || item.isFolder || ![SGCLDownloadManager.shared canRemoveDownloadedItem:item]) return nil;
    __weak typeof(self) weakSelf = self;
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Remove" handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
        [SGCLDownloadManager.shared removeDownloadedItem:item completion:^(NSError *error) {
            if (error) [weakSelf showError:error];
            [weakSelf.table reloadData];
            completionHandler(error == nil);
        }];
    }];
    remove.image = [UIImage systemImageNamed:@"trash"];
    return [UISwipeActionsConfiguration configurationWithActions:@[remove]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    SGCLDriveItem *item = [self itemAtIndexPath:indexPath];
    if (!item || item.isFolder || !item.isAudio || self.variantsByIdentifier[item.identifier].count > 1) return nil;
    __weak typeof(self) weakSelf = self;
    UIContextualAction *album = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Album" handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
        [weakSelf chooseAlbumForItem:item sourceView:sourceView];
        completionHandler(YES);
    }];
    album.image = [UIImage systemImageNamed:@"rectangle.stack.badge.plus"];
    album.backgroundColor = UIColor.systemIndigoColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[album]];
}

// Files stay in Documents root so Spotify Local Files continues to discover them.
- (void)chooseAlbumForItem:(SGCLDriveItem *)item sourceView:(UIView *)sourceView {
    SGCLDownloadStatus *status = [SGCLDownloadManager.shared statusForItem:item];
    BOOL tracked = [SGCLDownloadManager.shared canRemoveDownloadedItem:item];
    if (status.state == SGCLDownloadDone && !tracked) {
        [self showError:[NSError errorWithDomain:@"SGCLDownloadError" code:2 userInfo:@{NSLocalizedDescriptionKey:@"This file is in Local Files but was not downloaded by CloudLocal, so it can't be put in an album."}]];
        return;
    }
    NSString *current = [SGCLAlbums.shared albumForIdentifier:item.identifier];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Album" message:item.name preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    void (^apply)(NSString *) = ^(NSString *album) {
        if (tracked) {
            [SGCLAlbums.shared assignIdentifier:item.identifier toAlbum:album];
        } else {
            [SGCLAlbums.shared setPendingAlbum:album forItem:item];
            [SGCLDownloadManager.shared download:item];
            [weakSelf.table reloadData];
        }
    };
    for (NSString *name in [SGCLAlbums.shared albumNames]) {
        NSString *title = [name isEqualToString:current] ? [@"✓ " stringByAppendingString:name] : name;
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { apply(name); }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"New Album…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"New Album" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = @"Album name";
            field.autocapitalizationType = UITextAutocapitalizationTypeWords;
        }];
        [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [prompt addAction:[UIAlertAction actionWithTitle:@"Create" style:UIAlertActionStyleDefault handler:^(UIAlertAction *create) {
            NSString *name = [SGCLAlbums.shared createAlbumNamed:prompt.textFields.firstObject.text];
            if (name) apply(name);
        }]];
        [weakSelf presentViewController:prompt animated:YES completion:nil];
    }]];
    if (current.length && tracked) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"Remove from Album" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { apply(nil); }]];
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Delete Album “%@”", current] style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            NSError *restoreError = [SGCLDownloadManager.shared setAlbum:current active:YES];
            if (restoreError) { [weakSelf showError:restoreError]; return; }
            [SGCLAlbums.shared deleteAlbumNamed:current];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover) { popover.sourceView = sourceView ?: self.view; popover.sourceRect = (sourceView ?: self.view).bounds; }
    [self presentViewController:sheet animated:YES completion:nil];
}


- (void)downloadChanged:(NSNotification *)note {
    if (self.showingAlbums) {
        [self showAlbumFolders:[SGCLDownloadManager.shared downloadedItems] driveFolders:self.driveAlbumFolders ?: @[]];
    } else if (self.showingDownloads) {
        [self loadItems];
    } else {
        [self.table reloadData];
    }
}

- (void)applySearchText:(NSString *)text {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.query = trimmed.length ? trimmed : nil;
    [self loadItems];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    self.searchGeneration++;
    [searchBar resignFirstResponder];
    [self applySearchText:searchBar.text ?: @""];
}

- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar {
    [searchBar setShowsCancelButton:YES animated:YES];
}

- (void)searchBarTextDidEndEditing:(UISearchBar *)searchBar {
    [searchBar setShowsCancelButton:NO animated:YES];
}

- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    self.searchGeneration++;
    searchBar.text = @"";
    [searchBar resignFirstResponder];
    [self applySearchText:@""];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    NSUInteger generation = ++self.searchGeneration;
    NSString *snapshot = [searchText copy] ?: @"";
    if (!snapshot.length) {
        [self applySearchText:@""];
        return;
    }
    // Debounce keystrokes so typing doesn't launch a Drive request for every character.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation != self.searchGeneration || ![searchBar.text isEqualToString:snapshot]) return;
        [self applySearchText:snapshot];
    });
}

@end

static UIViewController *SGCLTopController(UIView *view) {
    UIResponder *responder = view;
    while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
    UIViewController *controller = (UIViewController *)responder;
    while (controller.presentedViewController) controller = controller.presentedViewController;
    return controller;
}

void SGCLPresentBrowserFromView(UIView *source) {
    UIViewController *presenter = SGCLTopController(source);
    if (!presenter || presenter.presentedViewController) return;
    SGCLBrowserController *browser = [SGCLBrowserController new];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:browser];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [presenter presentViewController:navigation animated:YES completion:nil];
}
