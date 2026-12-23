#ifndef FOXIUM_H
#define FOXIUM_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct FXShape FXShape;
typedef struct { char message[512]; } FXError;
typedef struct { double min[3], max[3], volume, center[3]; } FXMeasure;
typedef struct { float x, y, z; uint32_t face; } FXVertex;
typedef struct { FXVertex *vertices; size_t count; FXVertex *lines; size_t lineCount;
    // End offsets in the triangle and line buffers for the two bearing races.
    size_t innerEnd, outerEnd, innerLineEnd, outerLineEnd;
} FXMesh;
// Triangle vertices use zero-based face IDs. Line vertices carry one-based edge IDs in face.
// Detail selectors are one-based. Zero means no selector (both zero = all edges).
FXShape *fx_edges(const FXShape *base, uint32_t face, uint32_t edge, int chamfer, double size, FXError *error);
FXShape *fx_shell(const FXShape *base, uint32_t face, double thickness, FXError *error);

// Returned shapes and mesh buffers are owned by the caller. Calls on a shape
// must be serialized. Errors are written to a caller-owned output parameter.
FXShape *fx_box(double x, double y, double z, FXError *error);
FXShape *fx_cylinder(double radius, double height, FXError *error);
typedef struct { double u, v, bulge; } FXPoint; // bulge = tan(signed arc angle / 4)
typedef struct { double u,v,radius; } FXBore;
typedef struct { double x,y,z; } FXVector;
int fx_validate_path(int plane, const FXPoint *path, size_t count, FXError *error);
FXShape *fx_press(const FXShape *base, uint32_t face, double distance, FXError *error);
FXShape *fx_loft(int plane, const FXPoint *a, size_t na, const FXPoint *b, size_t nb, double height, FXError *error);
FXShape *fx_sweep(int plane, const FXPoint *path, size_t count, double radius, FXError *error);
FXShape *fx_bearing(double bore, double outer, double width, double ball, int count, FXError *error);
FXShape *fx_gear(int teeth, double module, double thickness, double bore, FXError *error);
FXShape *fx_thread(double diameter, double pitch, double height, FXError *error);
int fx_overlap(const FXShape *a, const FXShape *b, double *volume, FXError *error);
FXShape *fx_ellipse(int plane, double u, double v, double ru, double rv, double height, FXError *error);
typedef struct { FXVector origin,u,v; } FXFrame;
int fx_frame(const FXShape *base, uint32_t face, FXFrame *frame, FXError *error);
FXShape *fx_relief(const FXShape *base, uint32_t face, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double depth, int subtract, FXError *error);
FXShape *fx_revolve(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double degrees, FXError *error);
FXShape *fx_mirror(const FXShape *base, int plane, double offset, FXError *error);
int fx_validate_polygon(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, FXError *error);
FXShape *fx_extrude_polygon(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double height, FXError *error);
FXShape *fx_extrude(int plane, int circle, double u, double v,
                    double width, double length, double height, FXError *error);
FXShape *fx_transform(const FXShape *base, double x, double y, double z, int axis, double degrees, FXError *error);
FXShape *fx_fuse(const FXShape *base, const FXShape *tool, FXError *error);
FXShape *fx_common(const FXShape *base, const FXShape *tool, FXError *error);
FXShape *fx_cut(const FXShape *base, const FXShape *tool, FXError *error);
FXShape *fx_countersink(const FXShape *base, double u, double v, double diameter, double outer, int axis, FXError *error);
FXShape *fx_hole(const FXShape *base, double u, double v, double diameter, int axis, FXError *error);
FXShape *fx_import(const char *path, int brep, FXError *error);
int fx_export(const FXShape *shape, const char *path, int format, double deflection, FXError *error);
typedef struct { double x1, y1, x2, y2; int hidden; } FXLine;
typedef struct { double x, y, radius; } FXCircle;
typedef struct { FXLine *lines; size_t count; FXCircle *circles; size_t circleCount; } FXDrawing;
// 0 top, 1 front, 2 right, 3 XZ section at y (absolute mm).
int fx_drawing(const FXShape *shape, int view, double y, FXDrawing *out, FXError *error);
void fx_free_drawing(FXDrawing *out);
int fx_measure(const FXShape *shape, FXMeasure *result, FXError *error);
int fx_mesh(const FXShape *shape, double deflection, FXMesh *result, FXError *error);
void fx_free_shape(FXShape *shape);
void fx_free_mesh(FXMesh result);

// Open NURBS surface. A separate type on purpose: it has no volume and cannot reach
// fx_measure, fx_export or boolean operations. Release with fx_free_surface.
typedef struct FXSurface FXSurface;
// Control points by rows, rows * columns entries. Each side takes 2 to 16.
FXSurface *fx_surface(const FXVector *points, size_t rows, size_t columns, FXError *error);
int fx_surface_mesh(const FXSurface *surface, double deflection, FXMesh *result, FXError *error); // fx_free_mesh
void fx_free_surface(FXSurface *surface);

#ifdef __cplusplus
}
#endif
#endif
