#import "Refraction.h"
#import <objc/message.h>

// Aufbau wie die gleichnamigen Strukturen in QuartzCore (CAMeshVertex, CAMeshFace).
typedef struct { CGPoint from; CGFloat x, y, z; } TWVertex;
typedef struct { unsigned int index[4]; float w[4]; } TWFace;

Class TWBackdropClass(void) { return NSClassFromString(@"CABackdropLayer"); }

static id TWFilter(NSString *type) {
    Class filter = NSClassFromString(@"CAFilter");
    SEL make = NSSelectorFromString(@"filterWithType:");
    return [filter respondsToSelector:make] ? ((id (*)(id, SEL, id))objc_msgSend)(filter, make, type) : nil;
}

BOOL TWPrepareBackdrop(CALayer *layer, CGFloat blur, CGFloat saturation, CGFloat gain, CGFloat bias, CGFloat scale) {
    // Private Schlüssel können in einem iOS-Update verschwinden. Eine Ausnahme darf die App nicht beenden.
    @try {
        NSMutableArray *filters = [NSMutableArray array];
        if (saturation != 1 || gain != 1 || bias != 0) {
            id color = TWFilter(@"colorMatrix");
            if (!color) return NO;
            const float light[3] = { 0.2126f, 0.7152f, 0.0722f };
            // Vier Zeilen (r, g, b, a) mit je vier Faktoren und einem festen Anteil.
            float matrix[20] = { 0 };
            for (int row = 0; row < 3; row++) {
                for (int column = 0; column < 3; column++) matrix[row * 5 + column] = gain * (light[column] * (1 - saturation) + (row == column ? saturation : 0));
                matrix[row * 5 + 4] = bias;
            }
            matrix[18] = 1;
            [color setValue:[NSValue valueWithBytes:matrix objCType:"{CAColorMatrix=ffffffffffffffffffff}"] forKey:@"inputColorMatrix"];
            [filters addObject:color];
        }
        if (blur > 0) {
            id soft = TWFilter(@"gaussianBlur");
            if (!soft) return NO;
            [soft setValue:@(blur) forKey:@"inputRadius"];
            [soft setValue:@YES forKey:@"inputNormalizeEdges"];
            [filters addObject:soft];
        }
        layer.filters = filters;
        [layer setValue:@(scale) forKey:@"scale"];
        return YES;
    } @catch (NSException *problem) {
        layer.filters = nil;
        return NO;
    }
}

void TWBend(CALayer *layer, CGFloat radius, CGFloat depth, CGFloat shift, CGFloat zoom) {
    enum { arc = 12, ringCount = 12, around = 4 * (arc + 1), rows = 2 * (arc + 1), vertexCount = around * ringCount, faceCount = around * (ringCount - 1) + rows - 1 };
    // Anteil der Kantenbreite. Außen dicht, weil dort am stärksten gebogen wird, der erste Ring liegt knapp außerhalb.
    static const CGFloat steps[ringCount - 1] = { -0.08, 0, 0.06, 0.13, 0.21, 0.3, 0.4, 0.52, 0.66, 0.82, 1 };

    CGSize size = layer.bounds.size;
    Class type = NSClassFromString(@"CAMutableMeshTransform");
    SEL make = NSSelectorFromString(@"meshTransformWithVertexCount:vertices:faceCount:faces:depthNormalization:");
    if (size.width < 2 || size.height < 2 || radius < 1 || ![type respondsToSelector:make]) return;
    radius = MIN(radius, MIN(size.width, size.height) / 2);
    depth = MIN(depth, radius * 0.9);

    TWVertex vertices[vertexCount];
    TWFace faces[faceCount];
    CGPoint centers[4] = {
        { radius, radius }, { size.width - radius, radius },
        { size.width - radius, size.height - radius }, { radius, size.height - radius },
    };
    for (int i = 0; i < around; i++) {
        int corner = i / (arc + 1), step = i % (arc + 1);
        CGFloat angle = M_PI + M_PI_2 * (corner + (CGFloat)step / arc), dx = cos(angle), dy = sin(angle);
        for (int ring = 0; ring < ringCount; ring++) {
            // Der letzte Ring bleibt knapp vor dem Mittelpunkt der Ecke: Flächen mit zusammenfallenden Punkten zeichnet iOS nicht.
            CGFloat d = ring < ringCount - 1 ? steps[ring] * depth : radius * 0.96;
            CGFloat rest = 1 - MIN(MAX(d / depth, 0), 1), source = MAX(d, 0) + shift * pow(rest, 2.4);
            TWVertex v;
            v.from = CGPointMake(0.5 + ((centers[corner].x + dx * (radius - source)) / size.width - 0.5) / zoom, 0.5 + ((centers[corner].y + dy * (radius - source)) / size.height - 0.5) / zoom);
            v.x = (centers[corner].x + dx * (radius - d)) / size.width;
            v.y = (centers[corner].y + dy * (radius - d)) / size.height;
            v.z = 0;
            vertices[ring * around + i] = v;
        }
    }
    int face = 0;
    for (unsigned int ring = 0; ring < ringCount - 1; ring++) {
        for (unsigned int i = 0; i < around; i++) {
            unsigned int next = (i + 1) % around, here = ring * around, inner = here + around;
            faces[face++] = (TWFace){ { here + i, here + next, inner + next, inner + i }, { 0, 0, 0, 0 } };
        }
    }
    // Die unverzerrte Mitte aus waagerechten Streifen zwischen linker und rechter Hälfte des letzten Rings, von oben nach unten.
    unsigned int core = around * (ringCount - 1);
    for (unsigned int row = 0; row < rows - 1; row++) {
        unsigned int left = core + (arc - row + around) % around, right = core + arc + 1 + row;
        unsigned int leftBelow = core + (arc - row - 1 + around) % around;
        faces[face++] = (TWFace){ { left, right, right + 1, leftBelow }, { 0, 0, 0, 0 } };
    }
    @try {
        id mesh = ((id (*)(id, SEL, NSUInteger, const TWVertex *, NSUInteger, const TWFace *, NSString *))objc_msgSend)(type, make, vertexCount, vertices, faceCount, faces, @"none");
        SEL divide = NSSelectorFromString(@"setSubdivisionSteps:");
        if ([mesh respondsToSelector:divide]) ((void (*)(id, SEL, int))objc_msgSend)(mesh, divide, 0);
        [layer setValue:mesh forKey:@"meshTransform"];
    } @catch (NSException *problem) {}
}
