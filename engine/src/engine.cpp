#include "internal.hpp"
#include <BRepBndLib.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <Bnd_Box.hxx>
#include <GProp_GProps.hxx>
#include <TopExp_Explorer.hxx>
#include <cmath>

using namespace foxium;

namespace foxium {
void dimension(double value) {
    if (!std::isfinite(value) || value < 0.001 || value > 10000)
        throw std::runtime_error("La dimensión debe estar entre 0.001 y 10000 mm");
}
void coordinate(double value) {
    if (!std::isfinite(value) || std::abs(value) > 10000)
        throw std::runtime_error("Coordenada fuera de rango");
}
const TopoDS_Shape &shapeOf(const FXShape *handle) {
    if (!handle) throw std::runtime_error("Selecciona un cuerpo");
    return handle->shape;
}
FXMeasure measure(const TopoDS_Shape &shape) {
    Bnd_Box bounds;
    BRepBndLib::AddOptimal(shape, bounds, false, false);
    FXMeasure result{};
    bounds.Get(result.min[0], result.min[1], result.min[2],
               result.max[0], result.max[1], result.max[2]);
    GProp_GProps properties;
    BRepGProp::VolumeProperties(shape, properties);
    result.volume = properties.Mass();
    const auto center = properties.CentreOfMass();
    center.Coord(result.center[0], result.center[1], result.center[2]);
    return result;
}
FXShape *checked(TopoDS_Shape shape, bool assembly) {
    if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid())
        throw std::runtime_error("El resultado B-Rep no es válido");
    TopExp_Explorer solids(shape, TopAbs_SOLID);
    if (!solids.More()) throw std::runtime_error("La operación no produjo un sólido");
    auto solid = solids.Current();
    solids.Next();
    if (assembly) return new FXShape{shape,true};
    if (solids.More()) throw std::runtime_error("La operación debe producir un único sólido");
    const double volume = measure(solid).volume;
    if (!std::isfinite(volume) || volume <= 0)
        throw std::runtime_error("El volumen del sólido debe ser positivo");
    return new FXShape{solid};
}

gp_Dir normal(int plane) {
    switch (plane) {
        case 0: return gp::DZ();
        case 1: return gp::DY();
        case 2: return gp::DX();
        default: throw std::runtime_error("Plano no válido");
    }
}
gp_Pnt point(int plane, double u, double v, double d) {
    switch (plane) {
        case 0: return {u, v, d};
        case 1: return {u, d, v};
        case 2: return {d, u, v};
        default: throw std::runtime_error("Plano no válido");
    }
}
} // namespace foxium

FXShape *fx_box(double x, double y, double z, FXError *error) {
    return guarded(error, [&] {
        dimension(x); dimension(y); dimension(z);
        return checked(BRepPrimAPI_MakeBox(x, y, z).Shape());
    });
}
FXShape *fx_cylinder(double radius, double height, FXError *error) {
    return guarded(error, [&] {
        dimension(radius); dimension(height);
        return checked(BRepPrimAPI_MakeCylinder(radius, height).Shape());
    });
}

int fx_measure(const FXShape *handle, FXMeasure *result, FXError *error) {
    return guarded(error, [&] {
        if (!result) throw std::runtime_error("Falta el resultado");
        *result = measure(shapeOf(handle));
        return 1;
    });
}

void fx_free_shape(FXShape *shape) { delete shape; }
