// CloudLocal entry point and embedded Google Drive browser for Redesigned Your Library.
// All downloaded audio is delegated to SGCLDownloadManager, which writes into Spotify Documents.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/CloudLocal/SGCLDriveClient.h"
#import "Shared/CloudLocal/SGCLDownloadManager.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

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
@property(nonatomic, strong) UITableView *table;
@property(nonatomic, strong) UISearchBar *search;
@property(nonatomic, strong) UIActivityIndicatorView *spinner;
@property(nonatomic) NSUInteger requestGeneration;
@property(nonatomic) NSUInteger searchGeneration;
@end

@implementation SGCLBrowserController

- (instancetype)init {
    if ((self = [super init])) {
        _items = @[];
        _folderName = @"My Drive";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = self.folderName ?: @"Google Drive";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:(SGCLDriveClient.shared.signedIn ? @"Sign out" : @"Sign in")
        style:UIBarButtonItemStylePlain target:self action:@selector(authAction)];
    self.search = [[UISearchBar alloc] initWithFrame:CGRectZero];
    self.search.placeholder = @"Search Drive files and folders";
    self.search.showsCancelButton = NO;
    self.search.delegate = self;
    self.search.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.rowHeight = 82;
    self.table.estimatedRowHeight = 82;
    self.table.translatesAutoresizingMaskIntoConstraints = NO;
    self.search.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.search];
    [self.view addSubview:self.table];
    [NSLayoutConstraint activateConstraints:@[
        [self.search.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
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
    if (SGCLDriveClient.shared.signedIn) [self loadItems];
    else [self showSignedOut];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)showSignedOut {
    self.items = @[];
    [self.table reloadData];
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
        self.navigationItem.rightBarButtonItem.title = @"Sign in";
        [self showSignedOut];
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
        self.folderID = nil;
        self.folderName = @"My Drive";
        self.query = nil;
        self.search.text = @"";
        [self loadItems];
    }];
}

- (void)loadItems {
    NSUInteger generation = ++self.requestGeneration;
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
        self.items = results;
        if (!self.items.count) {
            UILabel *empty = [UILabel new];
            empty.text = self.query.length ? [NSString stringWithFormat:@"No matches for “%@”", self.query] : @"This folder is empty.";
            empty.textColor = UIColor.secondaryLabelColor;
            empty.textAlignment = NSTextAlignmentCenter;
            empty.numberOfLines = 0;
            self.table.backgroundView = empty;
        } else {
            self.table.backgroundView = nil;
        }
        [self.table reloadData];
    }];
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
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuse = @"CloudLocalDriveItem";
    SGCLDriveCell *cell = [tableView dequeueReusableCellWithIdentifier:reuse];
    if (!cell) cell = [[SGCLDriveCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuse];
    SGCLDriveItem *item = self.items[indexPath.row];
    cell.representedIdentifier = item.identifier;
    cell.nameLabel.text = item.name ?: @"Untitled";
    cell.coverView.image = [UIImage systemImageNamed:(item.isFolder ? @"folder.fill" : @"music.note")];
    cell.accessoryType = item.isFolder ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    if (item.isFolder) {
        cell.detailLabel.text = @"Folder";
    } else {
        SGCLDownloadStatus *status = [SGCLDownloadManager.shared statusForItem:item];
        if (status.state == SGCLDownloadRunning) {
            cell.detailLabel.text = status.progress >= 0 ? [NSString stringWithFormat:@"Downloading… %.0f%%", status.progress * 100] : @"Downloading…";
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
    SGCLDriveItem *item = self.items[indexPath.row];
    if (item.isFolder) {
        SGCLBrowserController *next = [SGCLBrowserController new];
        next.folderID = item.targetIdentifier.length ? item.targetIdentifier : item.identifier;
        next.folderName = item.name;
        [self.navigationController pushViewController:next animated:YES];
        // viewDidLoad starts the request once the pushed controller is on screen.
        return;
    }
    SGCLDownloadStatus *status = [SGCLDownloadManager.shared statusForItem:item];
    if (status.state == SGCLDownloadDone) return;
    [SGCLDownloadManager.shared download:item];
    [self.table reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    SGCLDriveItem *item = self.items[indexPath.row];
    if (item.isFolder || ![SGCLDownloadManager.shared canRemoveDownloadedItem:item]) return nil;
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


- (void)downloadChanged:(NSNotification *)note {
    [self.table reloadData];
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

// Put Drive immediately after Spotify's "Recents" sort label in the controls row,
// not in the title/header row. The label is found from its live rendered text so
// this remains aligned if Spotify changes the row's vertical position.
static UILabel *SGCLFindRecentsLabel(UIView *page) {
    __block UILabel *found = nil;
    SGForEachView(page, ^(UIView *view) {
        if (found || ![view isKindOfClass:UILabel.class]) return;
        NSString *text = ((UILabel *)view).text.lowercaseString;
        if ([text containsString:@"recents"] || [text containsString:@"recent"]) found = (UILabel *)view;
    });
    return found;
}

static void SGCLInstallLibraryButton(UIView *page) {
    UILabel *recents = SGCLFindRecentsLabel(page);
    if (!recents || !recents.window) return;

    // Attach to the full Library view, not Recents' small stack/container.
    // Using the narrow parent was clamping x to its left edge and covering the text.
    UIButton *button = objc_getAssociatedObject(page, &kCloudLocalButtonKey);
    if (!button) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:@"Drive" forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        button.tintColor = UIColor.labelColor;
        button.backgroundColor = [UIColor.secondarySystemBackgroundColor colorWithAlphaComponent:0.92];
        button.layer.cornerRadius = 14;
        button.clipsToBounds = YES;
        button.accessibilityLabel = @"Open CloudLocal Google Drive";
        [button addTarget:[SGCLLibraryButtonTarget shared] action:@selector(open:) forControlEvents:UIControlEventTouchUpInside];
        [page addSubview:button];
        objc_setAssociatedObject(page, &kCloudLocalButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (button.superview != page) {
        [button removeFromSuperview];
        [page addSubview:button];
    }

    CGRect labelFrame = [recents convertRect:recents.bounds toView:page];
    CGFloat width = 56.0, height = 30.0, gap = 12.0;
    CGFloat x = CGRectGetMaxX(labelFrame) + gap;
    CGFloat y = CGRectGetMidY(labelFrame) - height / 2.0;

    // If the trailing control leaves insufficient room, place Drive just before it
    // while preserving a clear gap after Recents. Never move it over the label.
    CGFloat rightInset = 52.0;
    CGFloat maxX = CGRectGetWidth(page.bounds) - rightInset - width;
    if (x > maxX) {
        // On unusually narrow layouts, keep the button immediately after Recents
        // and allow the trailing control to yield rather than covering the label.
        x = CGRectGetMaxX(labelFrame) + gap;
    }
    CGRect frame = CGRectMake(x, y, width, height);
    if (!CGRectEqualToRect(button.frame, frame)) button.frame = frame;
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
