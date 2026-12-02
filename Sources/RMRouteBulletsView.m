#import "RMRouteBulletsView.h"

const CGFloat RMRouteBulletSize = 20.0;
static const CGFloat RMBulletSpacing = 4.0;

NSString *RMSubwayBaseLine(NSString *line)
{
    if ([line isEqualToString:@"6X"] || [line isEqualToString:@"7X"] || [line isEqualToString:@"FX"]) {
        return [line substringToIndex:1];
    }
    return line;
}

NSArray *RMSubwayBaseLines(NSArray *lines)
{
    NSMutableOrderedSet *baseLines = [NSMutableOrderedSet orderedSetWithCapacity:lines.count];
    for (NSString *line in lines) {
        [baseLines addObject:RMSubwayBaseLine(line)];
    }
    return baseLines.array;
}

UIImage *RMRouteBulletImage(NSString *line)
{
    return line.length ? [UIImage imageNamed:[@"Route-" stringByAppendingString:RMSubwayBaseLine(line)]] : nil;
}

@implementation RMRouteBulletsView

- (void)setLines:(NSArray *)lines
{
    if ([_lines isEqualToArray:lines]) {
        return;
    }
    _lines = [lines copy];
    for (UIView *view in self.subviews) {
        [view removeFromSuperview];
    }
    for (NSString *line in self.lines) {
        UIImageView *bullet = [[UIImageView alloc] initWithImage:RMRouteBulletImage(line)];
        [self addSubview:bullet];
    }
    [self setNeedsLayout];
}

- (void)setPreferredBulletSize:(CGFloat)preferredBulletSize
{
    _preferredBulletSize = preferredBulletSize;
    [self setNeedsLayout];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    NSUInteger count = self.subviews.count;
    if (!count) {
        return;
    }
    CGFloat preferred = self.preferredBulletSize > 0.0 ? self.preferredBulletSize : RMRouteBulletSize;
    CGFloat spacing = MIN(RMBulletSpacing, floor(preferred / 5.0));
    CGFloat available = self.bounds.size.width - (count - 1) * spacing;
    CGFloat size = MAX(0.0, floor(MIN(preferred, available / count)));
    CGFloat x = 0.0;
    CGFloat y = floor((self.bounds.size.height - size) / 2.0);
    for (UIView *bullet in self.subviews) {
        bullet.frame = CGRectMake(x, y, size, size);
        x += size + spacing;
    }
}

@end
