// =============================================================================
//  IslandDrop.xm — 灵动岛下拉定位（第一版：视图树诊断定位）
//
//  目标（用户需求）：药丸保持小、不横向撑开，展开的通知/实时活动内容从药丸
//  正下方下拉出现。第一版不改动任何原生 frame，只在 SpringBoard 内遍历
//  SystemAperture 窗口子树，把窗口/容器/幕布/内容候选的层级与几何写入日志，
//  用于第二版精确定位可重定位的内容视图。
//
//  策略与边界：
//  - 仅注入 SpringBoard（IslandDrop.plist）。
//  - 私有类全部运行时 NSClassFromString 探测；类名/视图找不到时保持原生行为，
//    不 hook、不改 frame，避免找不到目标导致安全模式。
//  - 第一版 gXyEnableReposition = NO：预留下拉重定位分支，默认关闭只观测。
//  - 高频遍历加节流；日志写 /var/mobile/IslandDrop.log。
// =============================================================================

#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <math.h>
#import <stdarg.h>

// ----------------------------- 配置（硬编码默认，后续再加面板） -----------------------------

static const NSTimeInterval kXyScanInterval = 0.30;
static const NSInteger      kXyMaxDepth    = 6;
// 预留：第二版确认内容候选后打开，把内容定位到药丸正下方。
static BOOL                gXyEnableReposition = NO;
// 药丸底部到展开内容顶部的间距（pt），预留参数。
static const CGFloat       kXyDropGap = 6.0;

// 参考同类实测命中的私有类名关键词（不依赖具体类存在）。
static NSArray<NSString *> *XyApertureWindowKeywords(void) {
    return @[ @"systemaperture", @"aperture" ];
}
static NSArray<NSString *> *XyCurtainKeywords(void) {
    return @[ @"magicianscurtain", @"curtain" ];
}
static NSArray<NSString *> *XyContentKeywords(void) {
    return @[ @"element", @"presenter", @"content", @"expanded", @"scene",
              @"hero", @"attachment", @"primary", @"secondary", @"pill", @"card" ];
}

// ----------------------------- 日志 -----------------------------

static void XyLog(NSString *format, ...) {
    if (!format.length) return;
    va_list ap;
    va_start(ap, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);

    NSString *line = [NSString stringWithFormat:@"%@ %@\n",
                      [NSDate date].description, message];
    NSString *path = @"/var/mobile/IslandDrop.log";
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!handle) {
        [data writeToFile:path atomically:NO];
        return;
    }
    @try {
        [handle seekToEndOfFile];
        [handle writeData:data];
    } @catch (__unused NSException *e) {
    }
    [handle closeFile];
}

// ----------------------------- 视图定位（先定义基础遍历） -----------------------------

static NSString *XyClassKey(UIView *view) {
    if (!view) return @"(null)";
    return NSStringFromClass(view.class).lowercaseString;
}

static BOOL XyClassNameMatches(UIView *view, NSArray<NSString *> *keywords) {
    NSString *key = XyClassKey(view);
    for (NSString *kw in keywords) {
        if ([key containsString:kw]) return YES;
    }
    return NO;
}

static void XyCollectViews(UIView *root, NSMutableArray<UIView *> *out,
                            NSInteger depth, NSInteger maxDepth) {
    if (!root || depth > maxDepth) return;
    [out addObject:root];
    for (UIView *sub in root.subviews) {
        XyCollectViews(sub, out, depth + 1, maxDepth);
    }
}

static UIView *XyFindSubviewOfClass(UIView *root, NSArray<NSString *> *keywords,
                                     NSInteger depth, NSInteger maxDepth) {
    if (!root || depth > maxDepth) return nil;
    if (XyClassNameMatches(root, keywords)) return root;
    for (UIView *sub in root.subviews) {
        UIView *hit = XyFindSubviewOfClass(sub, keywords, depth + 1, maxDepth);
        if (hit) return hit;
    }
    return nil;
}

// 定位 SystemAperture 窗口：先按 scene windows 类名匹配，回退全 windows 子树找幕布。
static UIWindow *XyFindApertureWindow(void) {
    for (UIWindowScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *window in scene.windows) {
            if (XyClassNameMatches(window, XyApertureWindowKeywords())) return window;
        }
    }
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        if (XyClassNameMatches(window, XyApertureWindowKeywords())) return window;
        UIView *curtain = XyFindSubviewOfClass(window, XyCurtainKeywords(), 0, kXyMaxDepth);
        if (curtain) return window;
    }
    return nil;
}

static CGRect XyFrameInWindow(UIView *view, UIWindow *window) {
    if (!view) return CGRectNull;
    @try {
        return [view convertRect:view.bounds toView:window];
    } @catch (__unused NSException *e) {
        return view.frame;
    }
}

// 收集非幕布、最像展开内容的候选：类名命中关键词优先；否则取面积最大视图。
static UIView *XyPickContentCandidate(UIView *root, UIView *curtain,
                                       NSMutableArray<UIView *> *outMatched) {
    if (!root) return nil;
    NSMutableArray *all = [NSMutableArray array];
    XyCollectViews(root, all, 0, kXyMaxDepth);

    UIView *bestKeyword = nil;
    CGFloat bestKeywordArea = 0.0;
    UIView *bestArea = nil;
    CGFloat bestAreaValue = 0.0;

    for (UIView *v in all) {
        if (v == curtain) continue;
        if ([v isKindOfClass:[UIImageView class]]) continue;
        if (v.hidden || v.alpha <= 0.05) continue;
        CGRect f = v.bounds;
        CGFloat area = f.size.width * f.size.height;
        if (area <= 0.0) continue;
        if (XyClassNameMatches(v, XyContentKeywords())) {
            if (area > bestKeywordArea) { bestKeywordArea = area; bestKeyword = v; }
            if (outMatched) [outMatched addObject:v];
        }
        if (area > bestAreaValue) { bestAreaValue = area; bestArea = v; }
    }
    return bestKeyword ?: bestArea;
}

// ----------------------------- 诊断 dump -----------------------------

static NSString *XyRectDesc(CGRect r) {
    if (CGRectIsNull(r)) return @"null";
    return [NSString stringWithFormat:@"(%.1f,%.1f) %.1fx%.1f",
            CGRectGetMinX(r), CGRectGetMinY(r), CGRectGetWidth(r), CGRectGetHeight(r)];
}

// 第二版实现：把内容候选定位到药丸正下方。当前仅记录目标坐标草案。
static void XyApplyDropReposition(UIView *curtain, UIView *content, UIWindow *window) {
    CGRect pillFrame = XyFrameInWindow(curtain, window);
    CGRect contentFrame = XyFrameInWindow(content, window);
    if (CGRectIsNull(pillFrame) || CGRectIsNull(contentFrame)) return;

    CGFloat centerX = CGRectGetMidX(pillFrame);
    CGFloat topY = CGRectGetMaxY(pillFrame) + kXyDropGap;
    XyLog(@"  [drop-plan] content would move to centerX=%.1f top=%.1f size=%.1fx%.1f",
          centerX, topY, contentFrame.size.width, contentFrame.size.height);
    // 真正改 frame 在确认视图归属与系统约束后实现：
    // CATransaction 禁用动画 → 校正 frame → 主线程；被系统下一帧覆盖时改 hook 布局方法。
}

static void XyDumpTree(UIWindow *window) {
    if (!window) return;
    UIView *curtain = XyFindSubviewOfClass(window, XyCurtainKeywords(), 0, kXyMaxDepth);

    NSMutableArray<UIView *> *contentMatched = [NSMutableArray array];
    UIView *candidate = XyPickContentCandidate(window, curtain, contentMatched);

    XyLog(@"===== IslandDrop tree scan window=%@", NSStringFromClass(window.class));
    XyLog(@"  curtain=%@", curtain ? [NSString stringWithFormat:@"%@ frame=%@",
           NSStringFromClass(curtain.class), XyRectDesc(XyFrameInWindow(curtain, window))] : @"none");
    XyLog(@"  contentCandidate=%@ matched=%lu",
          candidate ? [NSString stringWithFormat:@"%@ frame=%@",
                       NSStringFromClass(candidate.class),
                       XyRectDesc(XyFrameInWindow(candidate, window))] : @"none",
          (unsigned long)contentMatched.count);

    NSMutableArray<UIView *> *all = [NSMutableArray array];
    XyCollectViews(window, all, 0, kXyMaxDepth);
    for (UIView *v in all) {
        CGRect f = XyFrameInWindow(v, window);
        NSString *tag = @"";
        if (v == curtain) tag = @"[CURTAIN]";
        else if (v == candidate) tag = @"[CONTENT?]";
        XyLog(@"  %@ %@ hidden=%d alpha=%.2f radius=%.1f sub=%lu frame=%@",
              tag, NSStringFromClass(v.class), v.hidden, v.alpha,
              v.layer.cornerRadius, (unsigned long)v.subviews.count, XyRectDesc(f));
    }

    // 预留：下拉重定位（当前关闭，不改动几何）。
    if (gXyEnableReposition && curtain && candidate) {
        XyApplyDropReposition(curtain, candidate, window);
    }
}

// ----------------------------- 扫描调度 -----------------------------

static void XyScanOnce(void) {
    UIWindow *window = XyFindApertureWindow();
    if (!window) return;
    XyDumpTree(window);
}

static void XyStartScanner(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:kXyScanInterval
                                                         repeats:YES
                                                           block:^(__unused NSTimer *t) {
            XyScanOnce();
        }];
        timer.tolerance = 0.1;
        XyScanOnce();
    });
}

%ctor {
    XyLog(@"IslandDrop loaded (springboard), reposition=%d, scan=%.2fs",
          gXyEnableReposition, kXyScanInterval);
    XyStartScanner();
}
