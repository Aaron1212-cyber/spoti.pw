// CloudLocal entry point and embedded Google Drive browser for Redesigned Your Library.
// All downloaded audio is delegated to SGCLDownloadManager, which writes into Spotify Documents.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/CloudLocal/SGCLDriveClient.h"
#import "Shared/CloudLocal/SGCLDownloadManager.h"
#import "Shared/CloudLocal/SGCLAlbums.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <math.h>

@interface SGCLDriveCell : UITableViewCell
@property(nonatomic, strong) UIImageView *coverView;
@property(nonatomic, strong) UILabel *nameLabel;
@property(nonatomic, strong) UILabel *detailLabel;
@property(nonatomic, copy) NSString *representedIdentifier;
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
        [self.contentView addSubview:_coverView]; [self.contentView addSubview:_nameLabel]; [self.contentView addSubview:_detailLabel];
        [NSLayoutConstraint activateConstraints:@[
            [_coverView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12],
            [_coverView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_coverView.widthAnchor constraintEqualToConstant:56], [_coverView.heightAnchor constraintEqualToConstant:56],
            [_nameLabel.leadingAnchor constraintEqualToAnchor:_coverView.trailingAnchor constant:12],
            [_nameLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12],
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
@property(nonatomic, strong) UITableView *table;
@property(nonatomic, strong) UISearchBar *search;
@property(nonatomic, strong) UISegmentedControl *modeControl;
@property(nonatomic, strong) UIActivityIndicatorView *spinner;
@property(nonatomic) NSUInteger requestGeneration;
@property(nonatomic) NSUInteger searchGeneration;
@property(nonatomic) BOOL showingDownloads;
@property(nonatomic) BOOL showingAlbums;
@property(nonatomic, copy) NSString *selectedAlbum;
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
        _folderName = @"My Drive";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = self.folderName ?: @"Google Drive";
    [self updateNavigationButton];
    self.search = [[UISearchBar alloc] initWithFrame:CGRectZero];
    self.search.placeholder = @"Search Drive files and folders";
    self.search.showsCancelButton = NO;
    self.search.delegate = self;
    self.search.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.modeControl = [[UISegmentedControl alloc] initWithItems:@[@"Drive", @"Downloaded", @"Albums"]];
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
    self.title = @"Google Drive";
    self.table.backgroundView = nil;
    UILabel *label = [UILabel new];
    label.text = @"Sign in to browse your Google Drive.";
    label.textColor = UIColor.secondaryLabelColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    self.table.backgroundView = label;
}

- (void)authAction {
    if (SGCLDriveClient.shared.signedIn) {
        [SGCLDriveClient.shared signOut];
        [self updateNavigationButton];
        if (self.showingDownloads || self.showingAlbums) [self loadItems];
        else [self showSignedOut];
        return;
    }
    [self signIn];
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
            [self showAlbumFolders:results];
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

- (void)showAlbumFolders:(NSArray<SGCLDriveItem *> *)downloads {
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    for (SGCLDriveItem *item in downloads) {
        NSString *album = [SGCLAlbums.shared albumForIdentifier:item.identifier] ?: @"";
        counts[album] = @([counts[album] unsignedIntegerValue] + 1);
    }

    NSString *needle = self.query.lowercaseString;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *album in [SGCLAlbums.shared albumNames]) {
        if (!needle.length || [album.lowercaseString containsString:needle]) [names addObject:album];
    }
    if ([counts[@""] unsignedIntegerValue] &&
        (!needle.length || [@"no album" containsString:needle] || [@"unsorted" containsString:needle])) {
        [names addObject:@""];
    }
    self.albumFolderNames = names;
    self.albumTrackCounts = counts;
    self.items = @[];
    self.sectionTitles = @[];
    self.sectionRows = @[];
    self.variantsByIdentifier = @{};
    self.table.backgroundView = nil;
    if (!names.count) {
        UILabel *empty = [UILabel new];
        empty.text = self.query.length ? @"No albums match your search." : @"No albums yet. Tap New Album to create one.";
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
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:(SGCLDriveClient.shared.signedIn ? @"Sign out" : @"Sign in")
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
    self.showingDownloads = sender.selectedSegmentIndex == 1;
    self.showingAlbums = sender.selectedSegmentIndex == 2;
    self.selectedAlbum = nil;
    self.search.placeholder = self.showingAlbums ? @"Search albums" : (self.showingDownloads ? @"Search downloaded songs" : @"Search Drive files and folders");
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
    if (self.showingAlbums) {
        NSString *album = self.albumFolderNames[indexPath.row];
        NSUInteger count = [self.albumTrackCounts[album] unsignedIntegerValue];
        cell.representedIdentifier = album;
        cell.nameLabel.text = album.length ? album : @"No Album";
        cell.detailLabel.text = [NSString stringWithFormat:@"%lu %@", (unsigned long)count, count == 1 ? @"song" : @"songs"];
        cell.coverView.image = [UIImage systemImageNamed:@"folder.fill"];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    SGCLDriveItem *item = [self itemAtIndexPath:indexPath];
    if (!item) return cell;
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
        } else {
            cell.detailLabel.text = item.size > 0 ? [NSByteCountFormatter stringFromByteCount:item.size countStyle:NSByteCountFormatterCountStyleFile] : @"Audio file";
        }
    }
    UIImage *cached = [SGCLArtworkCache() objectForKey:item.identifier];
    if (cached) {
        cell.coverView.image = cached;
    } else if (!item.isFolder && item.thumbnailURL.length) {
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
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.showingAlbums) {
        self.selectedAlbum = self.albumFolderNames[indexPath.row];
        self.showingAlbums = NO;
        self.showingDownloads = YES;
        self.modeControl.selectedSegmentIndex = 1;
        self.query = nil;
        self.search.text = @"";
        self.search.placeholder = @"Search downloaded songs";
        [self updateNavigationButton];
        [self loadItems];
        return;
    }
    SGCLDriveItem *item = [self itemAtIndexPath:indexPath];
    if (!item) return;
    if (item.isFolder) {
        SGCLBrowserController *next = [SGCLBrowserController new];
        next.folderID = item.targetIdentifier.length ? item.targetIdentifier : item.identifier;
        next.folderName = item.name;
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

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.showingAlbums) {
        NSString *album = self.albumFolderNames[indexPath.row];
        if (!album.length) return nil;
        __weak typeof(self) weakSelf = self;
        UIContextualAction *removeAlbum = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Delete" handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
            [SGCLAlbums.shared deleteAlbumNamed:album];
            [weakSelf loadItems];
            completionHandler(YES);
        }];
        return [UISwipeActionsConfiguration configurationWithActions:@[removeAlbum]];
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
            [SGCLAlbums.shared deleteAlbumNamed:current];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover) { popover.sourceView = sourceView ?: self.view; popover.sourceRect = (sourceView ?: self.view).bounds; }
    [self presentViewController:sheet animated:YES completion:nil];
}


- (void)downloadChanged:(NSNotification *)note {
    if (self.showingDownloads || self.showingAlbums) [self loadItems];
    else [self.table reloadData];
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

static char kCloudLocalButtonKey;

@interface SGCLLibraryButtonTarget : NSObject
+ (instancetype)shared;
- (void)open:(UIButton *)sender;
@end

static UIViewController *SGCLTopController(UIView *view) {
    UIResponder *responder = view;
    while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
    UIViewController *controller = (UIViewController *)responder;
    while (controller.presentedViewController) controller = controller.presentedViewController;
    return controller;
}

static void SGCLOpenBrowser(UIButton *sender) {
    UIViewController *presenter = SGCLTopController(sender);
    if (!presenter || presenter.presentedViewController) return;
    SGCLBrowserController *browser = [SGCLBrowserController new];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:browser];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [presenter presentViewController:navigation animated:YES completion:nil];
}

@implementation SGCLLibraryButtonTarget
+ (instancetype)shared {
    static SGCLLibraryButtonTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ target = [SGCLLibraryButtonTarget new]; });
    return target;
}
- (void)open:(UIButton *)sender { SGCLOpenBrowser(sender); }
@end

// Anchor Drive to the filter row in page coordinates; the sticky header can have a shorter
// frame than its filter-chip child, so anchoring to the header itself is unreliable.
static UICollectionView *SGCLFindLibraryCollection(UIView *page) {
    __block UICollectionView *found = nil;
    SGForEachView(page, ^(UIView *view) {
        if (found || ![NSStringFromClass(view.class) containsString:@"YourLibrarySwipeableCollectionViewCellContainer"]) return;
        for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview) {
            if ([ancestor isKindOfClass:UICollectionView.class]) { found = (UICollectionView *)ancestor; break; }
        }
    });
    return found;
}

static void SGCLInstallLibraryButton(UIView *page) {
    UICollectionView *list = SGCLFindLibraryCollection(page);
    __block UIView *chips = nil;
    SGForEachView(page, ^(UIView *view) {
        if (!chips && [NSStringFromClass(view.class) containsString:@"YourLibraryHeaderContentFiltersView"]) chips = view;
    });
    if (!list || !chips || chips.bounds.size.height <= 0) return;

    CGRect chipsFrame = SGFrameIn(chips, page);
    if (CGRectIsNull(chipsFrame) || CGRectIsEmpty(chipsFrame)) return;
    UIButton *button = objc_getAssociatedObject(page, &kCloudLocalButtonKey);
    if (!button) {
        UIEdgeInsets original = list.contentInset;
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:@"Drive" forState:UIControlStateNormal];
        [button setImage:[UIImage systemImageNamed:@"cloud"] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        button.tintColor = UIColor.labelColor;
        button.backgroundColor = [UIColor.secondarySystemBackgroundColor colorWithAlphaComponent:0.96];
        button.layer.cornerRadius = 12;
        button.clipsToBounds = YES;
        button.accessibilityLabel = @"Open CloudLocal Google Drive";
        UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
        configuration.contentInsets = NSDirectionalEdgeInsetsMake(0, 14, 0, 14);
        configuration.imagePadding = 4;
        button.configuration = configuration;
        [button addTarget:[SGCLLibraryButtonTarget shared] action:@selector(open:) forControlEvents:UIControlEventTouchUpInside];
        [page addSubview:button];
        objc_setAssociatedObject(page, &kCloudLocalButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIEdgeInsets inset = original;
        inset.top += 56.0;
        list.contentInset = inset;
        UIEdgeInsets indicators = list.verticalScrollIndicatorInsets;
        indicators.top += 56.0;
        list.verticalScrollIndicatorInsets = indicators;
        // Keep the first playlist row below the inserted Drive row on initial appearance.
        if (fabs(list.contentOffset.y + original.top) < 2.0) {
            [list setContentOffset:CGPointMake(list.contentOffset.x, -inset.top) animated:NO];
        }
    }
    CGFloat width = MIN(140.0, MAX(104.0, CGRectGetWidth(page.bounds) - 24.0));
    button.frame = CGRectMake(12.0, CGRectGetMaxY(chipsFrame) + 8.0, width, 44.0);
    [page bringSubviewToFront:button];
}

%hook _TtC28YourLibrary_YourLibraryXImpl15YourLibraryView
- (void)layoutSubviews {
    %orig;
    if (SGRedesignedUI()) SGCLInstallLibraryButton((UIView *)self);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
}
