#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Klasse der Ebene, die live zeigt, was hinter ihr liegt. Privat, nil falls iOS sie nicht mehr kennt.
Class _Nullable TWBackdropClass(void);

/// Unschärfe und Sättigung für die Hintergrundebene. NO, wenn iOS die Filter nicht annimmt.
BOOL TWPrepareBackdrop(CALayer *layer, CGFloat blur, CGFloat saturation, CGFloat scale);

/// Biegt den Inhalt der Ebene am Rand wie eine gewölbte Glaskante. depth: Breite der Kante, shift: Stärke, beides in Punkten.
void TWBend(CALayer *layer, CGFloat radius, CGFloat depth, CGFloat shift);

NS_ASSUME_NONNULL_END
