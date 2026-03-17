/*
 * AutoEnter.m
 *
 * Detects voice-input tool paste events (Cmd+V) and auto-presses Enter.
 * Config: ~/.config/autoenter/config.plist
 *
 * Build: ./build.sh
 * Requires: System Settings > Privacy & Security > Accessibility
 */

#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Carbon/Carbon.h>
#include <libproc.h>
#include <signal.h>

#define MAX_PIDS 16

// ─── Global State ───

static pid_t          g_source_pids[MAX_PIDS];
static int            g_source_pid_count = 0;
static BOOL           g_enabled = YES;
static CFMachPortRef  g_tap = NULL;
static CFRunLoopTimerRef g_timer = NULL;

// ─── Configurable (loaded from config.plist) ───

static CFTimeInterval g_delay_sec = 0.1;
static NSMutableArray *g_source_names  = nil;
static NSMutableArray *g_target_bundles = nil;

// ─── Config File ───

static NSString *config_path(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:
            @".config/autoenter/config.plist"];
}

static void save_config(void) {
    NSDictionary *config = @{
        @"delay": @(g_delay_sec),
        @"source_processes": [g_source_names copy],
        @"target_apps": [g_target_bundles copy]
    };
    [config writeToFile:config_path() atomically:YES];
}

static void load_config(void) {
    NSString *path = config_path();
    NSDictionary *config = [NSDictionary dictionaryWithContentsOfFile:path];

    if (config) {
        NSNumber *delay = config[@"delay"];
        if (delay) g_delay_sec = [delay doubleValue];

        NSArray *names = config[@"source_processes"];
        if (names) g_source_names = [names mutableCopy];

        NSArray *bundles = config[@"target_apps"];
        if (bundles) g_target_bundles = [bundles mutableCopy];
    }

    if (!g_source_names) {
        g_source_names = [@[@"Typeless", @"shandianshuo"] mutableCopy];
    }
    if (!g_target_bundles) {
        g_target_bundles = [@[
            @"com.microsoft.VSCode",
            @"com.microsoft.VSCodeInsiders",
            @"com.tencent.xinWeChat",
            @"com.electron.lark"
        ] mutableCopy];
    }
}

static void ensure_config_exists(void) {
    NSString *path = config_path();
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:path]) return;

    NSString *dir = [path stringByDeletingLastPathComponent];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                   attributes:nil error:nil];

    NSDictionary *defaults = @{
        @"delay": @(0.1),
        @"source_processes": @[@"Typeless", @"shandianshuo"],
        @"target_apps": @[
            @"com.microsoft.VSCode",
            @"com.microsoft.VSCodeInsiders",
            @"com.tencent.xinWeChat",
            @"com.electron.lark"
        ]
    };
    [defaults writeToFile:path atomically:YES];
}

// ─── Process Scanning ───

static void refresh_source_pids(void) {
    @autoreleasepool {
        int buf_size = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
        if (buf_size <= 0) return;

        pid_t *pids = malloc(buf_size);
        if (!pids) return;

        int actual = proc_listpids(PROC_ALL_PIDS, 0, pids, buf_size);
        int count = actual / (int)sizeof(pid_t);

        // Take a snapshot of source names to avoid mutation during iteration
        NSArray *names = [g_source_names copy];

        int found = 0;
        for (int i = 0; i < count && found < MAX_PIDS; i++) {
            if (pids[i] == 0) continue;
            char name[256] = {0};
            proc_name(pids[i], name, sizeof(name));
            for (NSString *target in names) {
                if (strstr(name, [target UTF8String])) {
                    g_source_pids[found++] = pids[i];
                    break;
                }
            }
        }
        g_source_pid_count = found;
        free(pids);
    }
}

static BOOL is_source_pid(pid_t pid) {
    for (int i = 0; i < g_source_pid_count; i++) {
        if (g_source_pids[i] == pid) return YES;
    }
    return NO;
}

// ─── Frontmost App Detection ───

static BOOL is_target_app_frontmost(void) {
    NSRunningApplication *app = [[NSWorkspace sharedWorkspace] frontmostApplication];
    if (!app) return NO;
    NSString *bid = app.bundleIdentifier;
    if (!bid) return NO;
    NSArray *bundles = [g_target_bundles copy];
    for (NSString *target in bundles) {
        if ([bid isEqualToString:target]) return YES;
    }
    return NO;
}

// ─── Simulate Enter ───

static void post_enter(void) {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    CGEventRef down = CGEventCreateKeyboardEvent(source, kVK_Return, true);
    CGEventRef up   = CGEventCreateKeyboardEvent(source, kVK_Return, false);
    CGEventSetFlags(down, 0);
    CGEventSetFlags(up, 0);
    CGEventPost(kCGHIDEventTap, down);
    CGEventPost(kCGHIDEventTap, up);
    if (source) CFRelease(source);
    if (down)   CFRelease(down);
    if (up)     CFRelease(up);
}

// ─── Debounce Timer ───

static void timer_fired(CFRunLoopTimerRef timer, void *info) {
    (void)timer; (void)info;
    @autoreleasepool {
        if (g_timer) {
            CFRelease(g_timer);
            g_timer = NULL;
        }
        if (g_enabled && is_target_app_frontmost()) {
            post_enter();
        }
    }
}

static void reset_timer(void) {
    if (g_timer) {
        CFRunLoopTimerInvalidate(g_timer);
        CFRelease(g_timer);
        g_timer = NULL;
    }
    g_timer = CFRunLoopTimerCreate(
        kCFAllocatorDefault,
        CFAbsoluteTimeGetCurrent() + g_delay_sec,
        0, 0, 0, timer_fired, NULL
    );
    CFRunLoopAddTimer(CFRunLoopGetMain(), g_timer, kCFRunLoopCommonModes);
}

// ─── CGEvent Tap Callback ───

static CGEventRef event_callback(CGEventTapProxy proxy, CGEventType type,
                                  CGEventRef event, void *refcon) {
    (void)proxy; (void)refcon;

    if (type == kCGEventTapDisabledByTimeout ||
        type == kCGEventTapDisabledByUserInput) {
        CGEventTapEnable(g_tap, true);
        return event;
    }

    if (type != kCGEventKeyDown) return event;

    @autoreleasepool {
        CGKeyCode    keyCode = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
        CGEventFlags flags   = CGEventGetFlags(event);

        // Ctrl+Shift+Enter → toggle
        if (keyCode == kVK_Return &&
            (flags & kCGEventFlagMaskControl) &&
            (flags & kCGEventFlagMaskShift)) {
            g_enabled = !g_enabled;
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter]
                    postNotificationName:@"ToggleAutoEnter" object:nil];
            });
            return NULL;
        }

        if (!g_enabled) return event;

        pid_t src = (pid_t)CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID);
        if (!is_source_pid(src)) return event;

        BOOL cmdDown = (flags & kCGEventFlagMaskCommand) != 0;
        if (cmdDown && keyCode == kVK_ANSI_V) {
            if (is_target_app_frontmost()) {
                reset_timer();
            }
        }
    }

    return event;
}

// ─── Preferences Window Controller ───

@interface PreferencesWindowController : NSWindowController
    <NSTableViewDataSource, NSTableViewDelegate>
@property (strong) NSTableView *sourceTable;
@property (strong) NSTableView *targetTable;
@property (strong) NSSlider    *delaySlider;
@property (strong) NSTextField *delayLabel;
@property (strong) NSButton    *statusToggle;
@end

@implementation PreferencesWindowController

- (instancetype)init {
    CGFloat W = 480, H = 640;
    NSRect sf = [[NSScreen mainScreen] frame];
    CGFloat x = NSMidX(sf) - W / 2;
    CGFloat y = NSMidY(sf) - H / 2;

    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(x, y, W, H)
                  styleMask:NSWindowStyleMaskTitled
                           | NSWindowStyleMaskClosable
                           | NSWindowStyleMaskFullSizeContentView
                    backing:NSBackingStoreBuffered
                      defer:NO];
    win.title = @"AutoEnter";
    win.titlebarAppearsTransparent = YES;
    win.releasedWhenClosed = NO;
    win.movableByWindowBackground = YES;

    self = [super initWithWindow:win];
    if (!self) return nil;

    // ─── Background ───
    NSVisualEffectView *bg = [[NSVisualEffectView alloc]
        initWithFrame:NSMakeRect(0, 0, W, H)];
    bg.material = NSVisualEffectMaterialWindowBackground;
    bg.state = NSVisualEffectStateActive;
    bg.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    bg.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [win.contentView addSubview:bg positioned:NSWindowBelow relativeTo:nil];

    NSView *cv = win.contentView;
    CGFloat pad = 24;
    CGFloat cardW = W - 2 * pad;
    CGFloat curY = H - 52;  // below transparent titlebar

    // ─── Header: icon + title + subtitle ───
    curY -= 12;
    NSImageView *iconView = [[NSImageView alloc]
        initWithFrame:NSMakeRect(pad, curY - 40, 40, 40)];
    NSImage *appIcon = [NSImage imageNamed:NSImageNameApplicationIcon];
    iconView.image = appIcon;
    [cv addSubview:iconView];

    NSTextField *titleLabel = [NSTextField labelWithString:@"AutoEnter"];
    titleLabel.font = [NSFont systemFontOfSize:22 weight:NSFontWeightBold];
    titleLabel.textColor = [NSColor labelColor];
    titleLabel.frame = NSMakeRect(pad + 50, curY - 18, 200, 26);
    [cv addSubview:titleLabel];

    NSTextField *subtitleLabel = [NSTextField labelWithString:
        @"语音输入自动回车工具"];
    subtitleLabel.font = [NSFont systemFontOfSize:12];
    subtitleLabel.textColor = [NSColor secondaryLabelColor];
    subtitleLabel.frame = NSMakeRect(pad + 50, curY - 38, 200, 16);
    [cv addSubview:subtitleLabel];

    // Status toggle on the right
    self.statusToggle = [[NSButton alloc]
        initWithFrame:NSMakeRect(W - pad - 60, curY - 30, 60, 26)];
    self.statusToggle.bezelStyle = NSBezelStyleRounded;
    self.statusToggle.title = g_enabled ? @"运行中" : @"已暂停";
    self.statusToggle.contentTintColor = g_enabled
        ? [NSColor systemGreenColor] : [NSColor secondaryLabelColor];
    self.statusToggle.target = self;
    self.statusToggle.action = @selector(toggleStatus:);
    [cv addSubview:self.statusToggle];

    curY -= 56;

    // ─── Card 1: 延迟设置 ───
    CGFloat card1H = 80;
    curY -= card1H;
    NSView *card1 = [self makeCardInParent:cv
        frame:NSMakeRect(pad, curY, cardW, card1H)];

    // SF Symbol: timer
    [self addSFSymbol:@"timer" toView:card1
                   at:NSMakePoint(16, card1H - 32)];

    NSTextField *delayTitle = [NSTextField labelWithString:@"粘贴后延迟"];
    delayTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    delayTitle.textColor = [NSColor labelColor];
    delayTitle.frame = NSMakeRect(42, card1H - 34, 120, 18);
    [card1 addSubview:delayTitle];

    NSTextField *delayHint = [NSTextField labelWithString:
        @"粘贴完成后等待多久再按回车"];
    delayHint.font = [NSFont systemFontOfSize:11];
    delayHint.textColor = [NSColor tertiaryLabelColor];
    delayHint.frame = NSMakeRect(42, card1H - 52, 250, 14);
    [card1 addSubview:delayHint];

    self.delaySlider = [[NSSlider alloc] initWithFrame:
        NSMakeRect(16, 12, cardW - 80, 20)];
    self.delaySlider.minValue = 0.05;
    self.delaySlider.maxValue = 1.0;
    self.delaySlider.doubleValue = g_delay_sec;
    self.delaySlider.target = self;
    self.delaySlider.action = @selector(delayChanged:);
    [card1 addSubview:self.delaySlider];

    self.delayLabel = [NSTextField labelWithString:
        [NSString stringWithFormat:@"%.0f ms", g_delay_sec * 1000]];
    self.delayLabel.font = [NSFont monospacedDigitSystemFontOfSize:12
                                                            weight:NSFontWeightMedium];
    self.delayLabel.textColor = [NSColor secondaryLabelColor];
    self.delayLabel.alignment = NSTextAlignmentRight;
    self.delayLabel.frame = NSMakeRect(cardW - 60, 12, 50, 18);
    [card1 addSubview:self.delayLabel];

    curY -= 16;

    // ─── Card 2: 语音输入进程 ───
    CGFloat tableH = 100;
    CGFloat card2H = tableH + 76;
    curY -= card2H;
    NSView *card2 = [self makeCardInParent:cv
        frame:NSMakeRect(pad, curY, cardW, card2H)];

    [self addSFSymbol:@"mic.fill" toView:card2
                   at:NSMakePoint(16, card2H - 32)];

    NSTextField *srcTitle = [NSTextField labelWithString:@"语音输入来源"];
    srcTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    srcTitle.textColor = [NSColor labelColor];
    srcTitle.frame = NSMakeRect(42, card2H - 34, 200, 18);
    [card2 addSubview:srcTitle];

    NSTextField *srcHint = [NSTextField labelWithString:
        @"识别这些进程发出的粘贴操作"];
    srcHint.font = [NSFont systemFontOfSize:11];
    srcHint.textColor = [NSColor tertiaryLabelColor];
    srcHint.frame = NSMakeRect(42, card2H - 52, 300, 14);
    [card2 addSubview:srcHint];

    // +/- buttons on the right of the title
    [self makeAddRemoveInCard:card2 y:card2H - 38 tag:1
                        width:cardW];

    self.sourceTable = [self makeTableInCard:card2
        frame:NSMakeRect(12, 12, cardW - 24, tableH) tag:1];

    curY -= 16;

    // ─── Card 3: 目标应用 ───
    CGFloat card3H = tableH + 76;
    curY -= card3H;
    NSView *card3 = [self makeCardInParent:cv
        frame:NSMakeRect(pad, curY, cardW, card3H)];

    [self addSFSymbol:@"app.dashed" toView:card3
                   at:NSMakePoint(16, card3H - 32)];

    NSTextField *tgtTitle = [NSTextField labelWithString:@"目标应用"];
    tgtTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    tgtTitle.textColor = [NSColor labelColor];
    tgtTitle.frame = NSMakeRect(42, card3H - 34, 200, 18);
    [card3 addSubview:tgtTitle];

    NSTextField *tgtHint = [NSTextField labelWithString:
        @"仅在这些应用的窗口中自动回车"];
    tgtHint.font = [NSFont systemFontOfSize:11];
    tgtHint.textColor = [NSColor tertiaryLabelColor];
    tgtHint.frame = NSMakeRect(42, card3H - 52, 300, 14);
    [card3 addSubview:tgtHint];

    [self makeAddRemoveInCard:card3 y:card3H - 38 tag:2
                        width:cardW];

    self.targetTable = [self makeTableInCard:card3
        frame:NSMakeRect(12, 12, cardW - 24, tableH) tag:2];

    curY -= 16;

    // ─── Bottom Buttons ───
    curY -= 8;
    NSButton *saveBtn = [[NSButton alloc]
        initWithFrame:NSMakeRect(W - pad - 90, curY, 90, 32)];
    saveBtn.bezelStyle = NSBezelStyleRounded;
    saveBtn.title = @"保存设置";
    saveBtn.keyEquivalent = @"\r";
    saveBtn.target = self;
    saveBtn.action = @selector(savePrefs:);
    saveBtn.contentTintColor = [NSColor controlAccentColor];
    [cv addSubview:saveBtn];

    NSButton *resetBtn = [[NSButton alloc]
        initWithFrame:NSMakeRect(pad, curY, 100, 32)];
    resetBtn.bezelStyle = NSBezelStyleRounded;
    resetBtn.title = @"恢复默认";
    resetBtn.target = self;
    resetBtn.action = @selector(resetDefaults:);
    [cv addSubview:resetBtn];

    // ─── Footer tip ───
    curY -= 24;
    NSTextField *footerTip = [NSTextField labelWithString:
        @"快捷键  Ctrl+Shift+Enter 可快速开关"];
    footerTip.font = [NSFont systemFontOfSize:11];
    footerTip.textColor = [NSColor tertiaryLabelColor];
    footerTip.alignment = NSTextAlignmentCenter;
    footerTip.frame = NSMakeRect(pad, curY, cardW, 14);
    [cv addSubview:footerTip];

    return self;
}

// ─── Card Factory ───

- (NSView *)makeCardInParent:(NSView *)parent frame:(NSRect)frame {
    NSVisualEffectView *card = [[NSVisualEffectView alloc] initWithFrame:frame];
    card.material = NSVisualEffectMaterialContentBackground;
    card.state = NSVisualEffectStateActive;
    card.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    card.wantsLayer = YES;
    card.layer.cornerRadius = 10;
    card.layer.masksToBounds = YES;
    [parent addSubview:card];
    return card;
}

// ─── SF Symbol Helper ───

- (void)addSFSymbol:(NSString *)name toView:(NSView *)view at:(NSPoint)pt {
    NSImage *img = [NSImage imageWithSystemSymbolName:name
        accessibilityDescription:nil];
    if (!img) return;
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:14
                                                        weight:NSFontWeightMedium];
    img = [img imageWithSymbolConfiguration:config];
    NSImageView *iv = [[NSImageView alloc]
        initWithFrame:NSMakeRect(pt.x, pt.y, 20, 20)];
    iv.image = img;
    iv.contentTintColor = [NSColor controlAccentColor];
    [view addSubview:iv];
}

// ─── Table Factory ───

- (NSTableView *)makeTableInCard:(NSView *)card
                           frame:(NSRect)frame
                             tag:(NSInteger)tag {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:frame];
    scroll.hasVerticalScroller = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    scroll.borderType = NSNoBorder;
    scroll.wantsLayer = YES;
    scroll.layer.cornerRadius = 6;
    scroll.layer.masksToBounds = YES;
    scroll.drawsBackground = NO;

    NSTableView *table = [[NSTableView alloc] initWithFrame:scroll.bounds];
    table.tag = tag;
    table.dataSource = self;
    table.delegate = self;
    table.headerView = nil;
    table.rowHeight = 26;
    table.usesAlternatingRowBackgroundColors = YES;
    table.backgroundColor = [NSColor clearColor];
    table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;
    table.style = NSTableViewStylePlain;

    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    col.width = frame.size.width - 16;
    col.editable = YES;
    [table addTableColumn:col];

    scroll.documentView = table;
    [card addSubview:scroll];
    return table;
}

- (void)makeAddRemoveInCard:(NSView *)card y:(CGFloat)y
                        tag:(NSInteger)tag width:(CGFloat)cardW {
    NSButton *addBtn = [[NSButton alloc]
        initWithFrame:NSMakeRect(cardW - 60, y, 22, 22)];
    addBtn.bezelStyle = NSBezelStyleRounded;
    addBtn.image = [NSImage imageWithSystemSymbolName:@"plus"
        accessibilityDescription:@"添加"];
    addBtn.imagePosition = NSImageOnly;
    addBtn.tag = tag;
    addBtn.target = self;
    addBtn.action = @selector(addItem:);
    [card addSubview:addBtn];

    NSButton *rmBtn = [[NSButton alloc]
        initWithFrame:NSMakeRect(cardW - 34, y, 22, 22)];
    rmBtn.bezelStyle = NSBezelStyleRounded;
    rmBtn.image = [NSImage imageWithSystemSymbolName:@"minus"
        accessibilityDescription:@"删除"];
    rmBtn.imagePosition = NSImageOnly;
    rmBtn.tag = tag;
    rmBtn.target = self;
    rmBtn.action = @selector(removeItem:);
    [card addSubview:rmBtn];
}

// ─── NSTableViewDataSource ───

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    if (tableView.tag == 1) return (NSInteger)g_source_names.count;
    return (NSInteger)g_target_bundles.count;
}

- (id)tableView:(NSTableView *)tableView
    objectValueForTableColumn:(NSTableColumn *)tableColumn
                          row:(NSInteger)row {
    (void)tableColumn;
    if (tableView.tag == 1) return g_source_names[row];
    return g_target_bundles[row];
}

- (void)tableView:(NSTableView *)tableView
    setObjectValue:(id)object
    forTableColumn:(NSTableColumn *)tableColumn
               row:(NSInteger)row {
    (void)tableColumn;
    NSString *val = (NSString *)object;
    if (!val || val.length == 0) return;
    if (tableView.tag == 1) g_source_names[row] = val;
    else g_target_bundles[row] = val;
}

// ─── Actions ───

- (void)toggleStatus:(id)sender {
    (void)sender;
    g_enabled = !g_enabled;
    self.statusToggle.title = g_enabled ? @"运行中" : @"已暂停";
    self.statusToggle.contentTintColor = g_enabled
        ? [NSColor systemGreenColor] : [NSColor secondaryLabelColor];
    // Also update the menu bar
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"ToggleAutoEnter" object:nil];
}

- (void)delayChanged:(NSSlider *)sender {
    double val = sender.doubleValue;
    val = round(val * 20.0) / 20.0;
    self.delayLabel.stringValue =
        [NSString stringWithFormat:@"%.0f ms", val * 1000];
}

- (void)addItem:(NSButton *)sender {
    if (sender.tag == 1) {
        [g_source_names addObject:@"新进程名"];
        [self.sourceTable reloadData];
        NSInteger row = (NSInteger)g_source_names.count - 1;
        [self.sourceTable selectRowIndexes:[NSIndexSet indexSetWithIndex:row]
                      byExtendingSelection:NO];
        [self.sourceTable editColumn:0 row:row withEvent:nil select:YES];
    } else {
        [g_target_bundles addObject:@"com.example.app"];
        [self.targetTable reloadData];
        NSInteger row = (NSInteger)g_target_bundles.count - 1;
        [self.targetTable selectRowIndexes:[NSIndexSet indexSetWithIndex:row]
                      byExtendingSelection:NO];
        [self.targetTable editColumn:0 row:row withEvent:nil select:YES];
    }
}

- (void)removeItem:(NSButton *)sender {
    NSTableView *table = (sender.tag == 1) ? self.sourceTable : self.targetTable;
    NSMutableArray *arr = (sender.tag == 1) ? g_source_names : g_target_bundles;

    NSInteger row = table.selectedRow;
    if (row < 0 || row >= (NSInteger)arr.count) return;
    [arr removeObjectAtIndex:row];
    [table reloadData];
}

- (void)savePrefs:(id)sender {
    (void)sender;
    [self.window makeFirstResponder:nil];

    double val = self.delaySlider.doubleValue;
    g_delay_sec = round(val * 20.0) / 20.0;

    save_config();
    refresh_source_pids();

    // 简洁的保存确认
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"已保存";
    alert.informativeText = @"配置已保存并立即生效。";
    alert.alertStyle = NSAlertStyleInformational;
    [alert addButtonWithTitle:@"好"];
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)resetDefaults:(id)sender {
    (void)sender;
    g_delay_sec = 0.1;
    g_source_names = [@[@"Typeless", @"shandianshuo"] mutableCopy];
    g_target_bundles = [@[
        @"com.microsoft.VSCode",
        @"com.microsoft.VSCodeInsiders",
        @"com.tencent.xinWeChat",
        @"com.electron.lark"
    ] mutableCopy];

    self.delaySlider.doubleValue = g_delay_sec;
    self.delayLabel.stringValue = @"100 ms";
    [self.sourceTable reloadData];
    [self.targetTable reloadData];
}

@end

// ─── AppDelegate ───

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property (strong) NSStatusItem *statusItem;
@property (strong) NSWindow     *hudWindow;
@property (strong) PreferencesWindowController *prefsController;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;

    // PID file
    NSString *pidPath = @"/tmp/autoenter.pid";
    NSString *pidStr  = [NSString stringWithFormat:@"%d", getpid()];
    [pidStr writeToFile:pidPath atomically:YES
               encoding:NSUTF8StringEncoding error:nil];

    // SIGUSR1 → toggle
    signal(SIGUSR1, SIG_IGN);
    dispatch_source_t sig = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0, dispatch_get_main_queue()
    );
    dispatch_source_set_event_handler(sig, ^{
        g_enabled = !g_enabled;
        [self updateUI];
        [self showHUD];
    });
    dispatch_resume(sig);

    // SIGUSR2 → reload config
    signal(SIGUSR2, SIG_IGN);
    dispatch_source_t sig2 = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR2, 0, dispatch_get_main_queue()
    );
    dispatch_source_set_event_handler(sig2, ^{
        load_config();
        refresh_source_pids();
    });
    dispatch_resume(sig2);

    // Toggle notification (from hotkey)
    [[NSNotificationCenter defaultCenter]
        addObserver:self selector:@selector(onToggle:)
               name:@"ToggleAutoEnter" object:nil];

    // Initial scan
    refresh_source_pids();

    // Refresh every 30s
    [NSTimer scheduledTimerWithTimeInterval:30.0 repeats:YES
                                     block:^(NSTimer *t) {
        (void)t;
        refresh_source_pids();
    }];

    // CGEvent Tap
    g_tap = CGEventTapCreate(
        kCGSessionEventTap,
        kCGHeadInsertEventTap,
        kCGEventTapOptionDefault,
        CGEventMaskBit(kCGEventKeyDown),
        event_callback, NULL
    );

    if (!g_tap) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText     = @"Accessibility Permission Required";
        alert.informativeText = @"Go to System Settings > Privacy & Security > "
                                 "Accessibility and allow AutoEnter.";
        alert.alertStyle      = NSAlertStyleCritical;
        [alert runModal];
        [NSApp terminate:nil];
        return;
    }

    CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(
        kCFAllocatorDefault, g_tap, 0
    );
    CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
    CFRelease(src);
    CGEventTapEnable(g_tap, true);

    // ─── Menu Bar ───
    self.statusItem = [[NSStatusBar systemStatusBar]
                        statusItemWithLength:NSVariableStatusItemLength];
    [self updateUI];

    NSMenu *menu = [[NSMenu alloc] init];

    NSMenuItem *toggleItem = [[NSMenuItem alloc]
        initWithTitle:@"自动回车"
               action:@selector(toggleEnabled:)
        keyEquivalent:@""];
    toggleItem.state = g_enabled ? NSControlStateValueOn : NSControlStateValueOff;
    toggleItem.tag   = 1;
    [menu addItem:toggleItem];

    [menu addItem:[NSMenuItem separatorItem]];

    [menu addItemWithTitle:@"设置..."
                    action:@selector(openPreferences:)
             keyEquivalent:@","];

    [menu addItem:[NSMenuItem separatorItem]];

    [menu addItemWithTitle:@"退出" action:@selector(quit:) keyEquivalent:@"q"];

    self.statusItem.menu = menu;
}

// ─── UI Updates ───

- (void)onToggle:(NSNotification *)note {
    (void)note;
    [self updateUI];
    [self showHUD];
}

- (void)updateUI {
    self.statusItem.button.title      = @"↩";
    self.statusItem.button.alphaValue = g_enabled ? 1.0 : 0.3;

    NSMenuItem *item = [self.statusItem.menu itemWithTag:1];
    item.state = g_enabled ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)toggleEnabled:(id)sender {
    (void)sender;
    g_enabled = !g_enabled;
    [self updateUI];
    [self showHUD];
}

// ─── Preferences ───

- (void)openPreferences:(id)sender {
    (void)sender;
    if (!self.prefsController) {
        self.prefsController = [[PreferencesWindowController alloc] init];
    }
    // Refresh data in case config was edited externally
    [self.prefsController.sourceTable reloadData];
    [self.prefsController.targetTable reloadData];
    self.prefsController.delaySlider.doubleValue = g_delay_sec;
    self.prefsController.delayLabel.stringValue =
        [NSString stringWithFormat:@"%.2fs", g_delay_sec];

    [self.prefsController.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

// ─── HUD Popup ───

- (void)showHUD {
    if (self.hudWindow) {
        [self.hudWindow close];
        self.hudWindow = nil;
    }

    CGFloat w = 160, h = 80;
    NSRect sf = [[NSScreen mainScreen] frame];
    CGFloat x = NSMidX(sf) - w / 2;
    CGFloat y = NSMidY(sf) - h / 2;

    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(x, y, w, h)
                  styleMask:NSWindowStyleMaskBorderless
                    backing:NSBackingStoreBuffered
                      defer:NO];
    win.backgroundColor       = [NSColor clearColor];
    win.opaque                = NO;
    win.level                 = NSStatusWindowLevel;
    win.ignoresMouseEvents    = YES;
    win.collectionBehavior    = NSWindowCollectionBehaviorCanJoinAllSpaces
                              | NSWindowCollectionBehaviorStationary;

    NSVisualEffectView *blur = [[NSVisualEffectView alloc]
        initWithFrame:NSMakeRect(0, 0, w, h)];
    blur.material         = NSVisualEffectMaterialHUDWindow;
    blur.state            = NSVisualEffectStateActive;
    blur.wantsLayer       = YES;
    blur.layer.cornerRadius  = 16;
    blur.layer.masksToBounds = YES;

    NSTextField *label = [NSTextField
        labelWithString:g_enabled ? @"ON" : @"OFF"];
    label.font      = [NSFont systemFontOfSize:32 weight:NSFontWeightBold];
    label.textColor = [NSColor whiteColor];
    label.alignment = NSTextAlignmentCenter;
    label.frame     = NSMakeRect(0, (h - 40) / 2, w, 40);

    [blur addSubview:label];
    win.contentView = blur;
    [win orderFront:nil];
    self.hudWindow = win;

    NSWindow *__weak weakWin = win;
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
            NSWindow *strongWin = weakWin;
            if (!strongWin || strongWin != self.hudWindow) return;
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                ctx.duration = 0.4;
                strongWin.animator.alphaValue = 0;
            } completionHandler:^{
                if (self.hudWindow == strongWin) {
                    [strongWin close];
                    self.hudWindow = nil;
                }
            }];
        }
    );
}

// ─── Quit ───

- (void)quit:(id)sender {
    (void)sender;
    [[NSFileManager defaultManager]
        removeItemAtPath:@"/tmp/autoenter.pid" error:nil];
    if (g_timer) {
        CFRunLoopTimerInvalidate(g_timer);
        g_timer = NULL;
    }
    [NSApp terminate:nil];
}

@end

// ─── main ───

int main(int argc, const char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        ensure_config_exists();
        load_config();

        NSApplication *app = [NSApplication sharedApplication];
        app.activationPolicy = NSApplicationActivationPolicyAccessory;

        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;

        [app run];
    }
    return 0;
}
