#import "RMStationListCell.h"
#import "RMRouteBulletsView.h"
#import "RMSubwayStation.h"

@interface RMStationListCell ()
@property (nonatomic, strong) RMRouteBulletsView *routeBullets;
@property (nonatomic, strong) UILabel *boroughLabel;
@end

@implementation RMStationListCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier
{
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self) {
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        self.textLabel.font = [UIFont boldSystemFontOfSize:16.0];
        self.routeBullets = [[RMRouteBulletsView alloc] init];
        [self.contentView addSubview:self.routeBullets];
        self.boroughLabel = [[UILabel alloc] init];
        self.boroughLabel.font = [UIFont systemFontOfSize:11.0];
        self.boroughLabel.backgroundColor = [UIColor clearColor];
        self.boroughLabel.textColor = [UIColor darkGrayColor];
        self.boroughLabel.highlightedTextColor = [UIColor whiteColor];
        self.boroughLabel.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:self.boroughLabel];
    }
    return self;
}

- (void)displayStation:(RMSubwayStation *)station showBorough:(BOOL)showBorough
{
    self.textLabel.text = station.title;
    self.routeBullets.lines = station.lines;
    self.boroughLabel.text = showBorough ? station.borough : nil;
    self.accessibilityLabel = showBorough
        ? [NSString stringWithFormat:@"%@, %@", station.title, station.borough] : station.title;
    self.accessibilityValue = [NSString stringWithFormat:@"Lines %@", [station.lines componentsJoinedByString:@", "]];
    [self setNeedsLayout];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat inset = 10.0;
    CGFloat width = self.contentView.bounds.size.width - 2.0 * inset;
    CGFloat boroughWidth = self.boroughLabel.text.length ? 64.0 : 0.0;
    CGFloat spacing = boroughWidth ? 4.0 : 0.0;
    self.textLabel.frame = CGRectMake(inset, 3.0, width - boroughWidth - spacing, 20.0);
    self.boroughLabel.frame = CGRectMake(inset + width - boroughWidth, 3.0, boroughWidth, 20.0);
    self.routeBullets.frame = CGRectMake(inset, 24.0, width, RMRouteBulletSize);
}

@end
