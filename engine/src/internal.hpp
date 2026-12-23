#pragma once
#include "foxium.h"
#include <Standard_Failure.hxx>
#include <TopoDS_Shape.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <cstdio>
#include <stdexcept>
#include <NCollection_IndexedMap.hxx>
#include <TopoDS_Face.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>

struct FXShape { TopoDS_Shape shape; bool assembly = false; };

namespace foxium {
using ShapeMap = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;

template<class Function>
auto guarded(FXError *error, Function action) noexcept -> decltype(action()) {
    if (error) *error = {};
    const auto report = [error](const char *message) {
        if (error) std::snprintf(error->message, sizeof(error->message), "%s",
                                 message ? message : "Error de geometría");
    };
    try { return action(); }
    catch (const Standard_Failure &failure) { report(failure.what()); }
    catch (const std::exception &failure) { report(failure.what()); }
    catch (...) { report("Error inesperado de geometría"); }
    return {};
}

void dimension(double value);
void coordinate(double value);
const TopoDS_Shape &shapeOf(const FXShape *handle);
FXMeasure measure(const TopoDS_Shape &shape);
FXShape *checked(TopoDS_Shape shape, bool assembly = false);
FXShape *cut(const TopoDS_Shape &base, const TopoDS_Shape &tool);
gp_Dir normal(int plane);
gp_Pnt point(int plane, double u, double v, double d = 0);
TopoDS_Face polygonFace(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes);
FXShape *prism(const TopoDS_Face &face, int plane, double height);
void triangulate(const TopoDS_Shape &shape, double deflection);
} // namespace foxium
