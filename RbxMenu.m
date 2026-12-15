// RbxMenu.m - overlay menu cho Roblox macOS
// Build: ./build.sh
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static atomic_uint gFrames;
static NSPanel *gMenu, *gToggle;
static NSTextView *gFlagView;
static NSTextField *gFpsLabel, *gStatus;

// ---------- đếm FPS thật của game (hook CAMetalLayer nextDrawable) ----------
static id (*orig_next)(id, SEL);
static id my_next(id self, SEL _cmd) {
    atomic_fetch_add(&gFrames, 1);
    return orig_next(self, _cmd);
}
static void HookFPS(void) {
    Method m = class_getInstanceMethod([CAMetalLayer class], @selector(nextDrawable));
    if (!m) return;
    orig_next = (void *)method_getImplementation(m);
    method_setImplementation(m, (IMP)my_next);
}

// ---------- panel ----------
@interface FloatPanel : NSPanel
@end
@implementation FloatPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

static NSButton *MakeBtn(NSString *title, id target, SEL action, NSRect f, NSColor *bg) {
    NSButton *b = [[NSButton alloc] initWithFrame:f];
    b.bordered = NO;
    b.wantsLayer = YES;
    b.layer.backgroundColor = bg.CGColor;
    b.layer.cornerRadius = 9;
    b.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{
        NSForegroundColorAttributeName: NSColor.whiteColor,
        NSFontAttributeName: [NSFont boldSystemFontOfSize:13]}];
    b.target = target;
    b.action = action;
    return b;
}

static NSTextField *MakeLabel(NSString *t, NSRect f, CGFloat size, NSColor *c) {
    NSTextField *l = [NSTextField labelWithString:t];
    l.frame = f;
    l.font = [NSFont boldSystemFontOfSize:size];
    l.textColor = c;
    return l;
}

// ---------- controller ----------
@interface RBXCtl : NSObject
@end
@implementation RBXCtl

- (void)toggle:(id)s {
    if (gMenu.isVisible) { [gMenu orderOut:nil]; }
    else { [gMenu orderFront:nil]; [gMenu makeKeyWindow]; }
}

- (void)tick:(NSTimer *)t {
    unsigned f = atomic_exchange(&gFrames, 0);
    gFpsLabel.stringValue = [NSString stringWithFormat:@"FPS: %u", f * 2];
}

// Nhập JSON {"FFlagX": true} hoặc từng dòng Name=value
- (void)apply:(id)s {
    NSString *text = gFlagView.string;
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    id obj = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding]
                                             options:0 error:nil];
    if ([obj isKindOfClass:NSDictionary.class]) {
        [d addEntriesFromDictionary:obj];
    } else {
        for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSRange r = [line rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"=:"]];
            if (r.location == NSNotFound) continue;
            NSCharacterSet *ws = NSCharacterSet.whitespaceCharacterSet;
            NSString *k = [[line substringToIndex:r.location] stringByTrimmingCharactersInSet:ws];
            NSString *v = [[line substringFromIndex:r.location + 1] stringByTrimmingCharactersInSet:ws];
            if (!k.length) continue;
            if ([v.lowercaseString isEqualToString:@"true"]) d[k] = @YES;
            else if ([v.lowercaseString isEqualToString:@"false"]) d[k] = @NO;
            else if ([v rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound && v.length)
                d[k] = @(v.longLongValue);
            else d[k] = v;
        }
    }
    if (!d.count) { gStatus.stringValue = @"Không có flag hợp lệ"; return; }
    NSString *dir = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents/MacOS/ClientSettings"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *js = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:nil];
    BOOL ok = [js writeToFile:[dir stringByAppendingPathComponent:@"ClientAppSettings.json"] atomically:YES];
    gStatus.stringValue = ok ? [NSString stringWithFormat:@"Đã lưu %lu flag (có hiệu lực khi vào lại game)", (unsigned long)d.count]
                             : @"Ghi file thất bại";
}

// Đọc log Roblox mới nhất để lấy placeId + jobId rồi join lại
- (void)rejoin:(id)s {
    NSString *logs = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/Roblox"];
    NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:logs error:nil];
    NSString *newest = nil; NSDate *nd = nil;
    for (NSString *f in files) {
        if (![f hasSuffix:@".log"]) continue;
        NSString *p = [logs stringByAppendingPathComponent:f];
        NSDate *m = [NSFileManager.defaultManager attributesOfItemAtPath:p error:nil].fileModificationDate;
        if (!nd || [m compare:nd] == NSOrderedDescending) { nd = m; newest = p; }
    }
    NSString *log = newest ? [NSString stringWithContentsOfFile:newest encoding:NSUTF8StringEncoding error:nil] : nil;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:
        @"Joining game '([0-9a-fA-F-]+)' place (\\d+)" options:0 error:nil];
    NSTextCheckingResult *last = [re matchesInString:log ?: @"" options:0 range:NSMakeRange(0, log.length)].lastObject;
    if (!last) { gStatus.stringValue = @"Không tìm thấy thông tin server trong log"; return; }
    NSString *job = [log substringWithRange:[last rangeAtIndex:1]];
    NSString *place = [log substringWithRange:[last rangeAtIndex:2]];
    NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:
        @"roblox://experiences/start?placeId=%@&gameInstanceId=%@", place, job]];
    gStatus.stringValue = @"Đang rejoin...";
    [NSWorkspace.sharedWorkspace openURL:u];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [NSApp terminate:nil];
    });
}
@end

static RBXCtl *gCtl;

// ---------- viền cầu vồng chạy quanh menu ----------
static void AddRainbowBorder(NSView *v, NSSize sz, CGFloat radius) {
    CALayer *host = [CALayer layer];
    host.frame = CGRectMake(0, 0, sz.width, sz.height);

    CGFloat d = hypot(sz.width, sz.height);
    CAGradientLayer *g = [CAGradientLayer layer];
    g.type = kCAGradientLayerConic;
    g.bounds = CGRectMake(0, 0, d, d);
    g.position = CGPointMake(sz.width / 2, sz.height / 2);
    NSMutableArray *cols = [NSMutableArray array];
    for (int i = 0; i <= 12; i++)
        [cols addObject:(id)[NSColor colorWithHue:(i % 12) / 12.0 saturation:0.85 brightness:1 alpha:1].CGColor];
    g.colors = cols;
    g.startPoint = CGPointMake(0.5, 0.5);
    g.endPoint = CGPointMake(0.5, 0.0);

    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    a.fromValue = @0; a.toValue = @(2 * M_PI);
    a.duration = 4; a.repeatCount = HUGE_VALF;
    [g addAnimation:a forKey:@"spin"];
    [host addSublayer:g];

    CAShapeLayer *mask = [CAShapeLayer layer];
    CGPathRef path = CGPathCreateWithRoundedRect(CGRectInset(host.bounds, 1.5, 1.5), radius, radius, NULL);
    mask.path = path; CGPathRelease(path);
    mask.fillColor = nil;
    mask.strokeColor = NSColor.whiteColor.CGColor;
    mask.lineWidth = 3;
    host.mask = mask;

    v.wantsLayer = YES;
    [v.layer addSublayer:host];
}

// ---------- dựng UI ----------
static void BuildUI(NSWindow *game) {
    gCtl = [RBXCtl new];
    NSRect gf = game.frame;
    NSSize sz = NSMakeSize(320, 340);

    // menu: kính mờ trong suốt
    gMenu = [[FloatPanel alloc] initWithContentRect:NSMakeRect(NSMinX(gf) + 16, NSMaxY(gf) - 64 - sz.height, sz.width, sz.height)
                                          styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                            backing:NSBackingStoreBuffered defer:NO];
    gMenu.opaque = NO;
    gMenu.backgroundColor = NSColor.clearColor;
    gMenu.hasShadow = YES;
    gMenu.level = NSFloatingWindowLevel;
    gMenu.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorCanJoinAllSpaces;
    gMenu.movableByWindowBackground = YES;

    NSVisualEffectView *fx = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, sz.width, sz.height)];
    fx.material = NSVisualEffectMaterialHUDWindow;
    fx.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    fx.state = NSVisualEffectStateActive;
    fx.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    fx.alphaValue = 0.88;
    fx.wantsLayer = YES;
    fx.layer.cornerRadius = 16;
    fx.layer.masksToBounds = YES;
    gMenu.contentView = fx;
    AddRainbowBorder(fx, sz, 16);

    NSColor *purple = [NSColor colorWithRed:0.58 green:0.25 blue:0.95 alpha:0.85];
    [fx addSubview:MakeLabel(@"Roblox Menu", NSMakeRect(18, 304, 200, 22), 16, NSColor.whiteColor)];
    gFpsLabel = MakeLabel(@"FPS: --", NSMakeRect(222, 306, 90, 18), 13, [NSColor colorWithRed:0.4 green:1 blue:0.6 alpha:1]);
    gFpsLabel.alignment = NSTextAlignmentRight;
    [fx addSubview:gFpsLabel];

    [fx addSubview:MakeLabel(@"FastFlags (JSON hoặc Name=value mỗi dòng)", NSMakeRect(18, 280, 290, 16), 11, [NSColor colorWithWhite:1 alpha:0.7])];

    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(18, 138, 284, 138)];
    sv.hasVerticalScroller = YES;
    sv.drawsBackground = NO;
    sv.wantsLayer = YES;
    sv.layer.cornerRadius = 8;
    sv.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:0.35].CGColor;
    gFlagView = [[NSTextView alloc] initWithFrame:sv.bounds];
    gFlagView.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    gFlagView.textColor = NSColor.whiteColor;
    gFlagView.drawsBackground = NO;
    gFlagView.insertionPointColor = NSColor.whiteColor;
    gFlagView.automaticQuoteSubstitutionEnabled = NO;
    gFlagView.automaticDashSubstitutionEnabled = NO;
    gFlagView.string = @"DFIntTaskSchedulerTargetFps=240";
    sv.documentView = gFlagView;
    [fx addSubview:sv];

    [fx addSubview:MakeBtn(@"Apply Flags", gCtl, @selector(apply:), NSMakeRect(18, 94, 284, 34), purple)];
    [fx addSubview:MakeBtn(@"Rejoin", gCtl, @selector(rejoin:), NSMakeRect(18, 52, 284, 34), [NSColor colorWithRed:0.15 green:0.6 blue:0.95 alpha:0.85])];
    gStatus = MakeLabel(@"Sẵn sàng", NSMakeRect(18, 16, 284, 28), 11, [NSColor colorWithWhite:1 alpha:0.7]);
    gStatus.maximumNumberOfLines = 2;
    [fx addSubview:gStatus];

    // nút tím tròn: ẩn/hiện menu
    gToggle = [[FloatPanel alloc] initWithContentRect:NSMakeRect(NSMinX(gf) + 16, NSMaxY(gf) - 56, 40, 40)
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered defer:NO];
    gToggle.opaque = NO;
    gToggle.backgroundColor = NSColor.clearColor;
    gToggle.hasShadow = NO;
    gToggle.level = NSFloatingWindowLevel;
    gToggle.collectionBehavior = gMenu.collectionBehavior;
    NSButton *tb = MakeBtn(@"≡", gCtl, @selector(toggle:), NSMakeRect(0, 0, 40, 40), purple);
    tb.layer.cornerRadius = 20;
    gToggle.contentView = tb;

    [game addChildWindow:gMenu ordered:NSWindowAbove];
    [game addChildWindow:gToggle ordered:NSWindowAbove];
    [gToggle orderFront:nil];
    [gMenu orderFront:nil];

    [NSTimer scheduledTimerWithTimeInterval:0.5 target:gCtl selector:@selector(tick:) userInfo:nil repeats:YES];
}

static void WaitForWindow(void) {
    NSWindow *w = NSApp.mainWindow ?: NSApp.windows.firstObject;
    if (w && w.isVisible && w.frame.size.width > 300) { BuildUI(w); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WaitForWindow(); });
}

__attribute__((constructor))
static void rbx_init(void) {
    HookFPS();
    dispatch_async(dispatch_get_main_queue(), ^{ WaitForWindow(); });
}
