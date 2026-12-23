#include "internal.hpp"
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <numbers>
#include <BRepAdaptor_Surface.hxx>
#include <gp_Pln.hxx>
#include <BRepGProp.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <TopExp.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakeCone.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRep_Tool.hxx>
#include <GProp_GProps.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <cmath>
#include <memory>

using namespace foxium;

namespace foxium {
FXShape *cut(const TopoDS_Shape &base, const TopoDS_Shape &tool) {
    BRepAlgoAPI_Cut operation(base, tool);
    if (!operation.IsDone() || operation.HasErrors())
        throw std::runtime_error("Falló la resta de sólidos");
    std::unique_ptr<FXShape> result(checked(operation.Shape()));
    if (measure(base).volume - measure(result->shape).volume <= 1e-9)
        throw std::runtime_error("El corte no intersecta el cuerpo");
    return result.release();
}
} // namespace foxium

namespace  {
TopoDS_Face selectedFace(const TopoDS_Shape &shape, uint32_t number) {
    uint32_t index = 0;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next())
        if (++index == number) return TopoDS::Face(it.Current());
    throw std::runtime_error("La cara seleccionada no existe");
}

gp_Ax3 faceAxes(const FXShape *base, uint32_t number) {
    auto face = selectedFace(shapeOf(base),number);
    BRepAdaptor_Surface surface(face);
    if (surface.GetType()!=GeomAbs_Plane) throw std::runtime_error("Selecciona una cara plana");
    GProp_GProps props;
    BRepGProp::SurfaceProperties(face,props);
    auto n = surface.Plane().Axis().Direction();
    if (face.Orientation()==TopAbs_REVERSED) n.Reverse();
    auto u = std::abs(n.X()) < 0.95 ? gp::DX() : gp::DY();
    return gp_Ax3(props.CentreOfMass(),n,u);
}

template<class Builder>
FXShape *dressEdges(Builder &builder, const TopoDS_Shape &shape, uint32_t face, uint32_t edge, double size) {
    if (face && edge) throw std::runtime_error("Elige una cara o una arista");
    ShapeMap edges;
    if (face) TopExp::MapShapes(selectedFace(shape, face), TopAbs_EDGE, edges);
    else TopExp::MapShapes(shape, TopAbs_EDGE, edges);
    if (edge > static_cast<uint32_t>(edges.Extent())) throw std::runtime_error("Arista inexistente");
    for (int i = 1; i <= edges.Extent(); ++i) {
        if (edge && edge != static_cast<uint32_t>(i)) continue;
        const auto &e = TopoDS::Edge(edges(i));
        if (!BRep_Tool::Degenerated(e) && !builder.Contour(e)) builder.Add(size, e);
    }
    if (!builder.NbContours()) throw std::runtime_error("No hay aristas compatibles en la selección");
    builder.Build();
    if (!builder.IsDone()) throw std::runtime_error("Prueba una medida menor u otra arista");
    return checked(builder.Shape());
}
}

int fx_overlap(const FXShape *a, const FXShape *b, double *volume, FXError *error) {
    return guarded(error,[&] {
        if (!volume) throw std::runtime_error("Falta volumen");
        BRepAlgoAPI_Common common(shapeOf(a),shapeOf(b));
        if (!common.IsDone() || common.HasErrors()) throw std::runtime_error("No se pudo calcular la interferencia");
        GProp_GProps props;
        BRepGProp::VolumeProperties(common.Shape(),props);
        *volume = props.Mass();
        return 1;
    });
}

FXShape *fx_edges(const FXShape *base, uint32_t face, uint32_t edge, int chamfer, double size, FXError *error) {
    return guarded(error, [&] {
        dimension(size);
        const auto &shape = shapeOf(base);
        if (chamfer) {
            BRepFilletAPI_MakeChamfer builder(shape);
            return dressEdges(builder, shape, face, edge, size);
        }
        BRepFilletAPI_MakeFillet builder(shape);
        return dressEdges(builder, shape, face, edge, size);
    });
}

FXShape *fx_shell(const FXShape *base, uint32_t face, double thickness, FXError *error) {
    return guarded(error, [&] {
        dimension(thickness);
        const auto &shape = shapeOf(base);
        const auto before = measure(shape);
        for (int i = 0; i < 3; ++i)
            if (thickness >= before.max[i] - before.min[i])
                throw std::runtime_error("Espesor excesivo para este cuerpo");
        NCollection_List<TopoDS_Shape> opening;
        opening.Append(selectedFace(shape, face));
        BRepOffsetAPI_MakeThickSolid shell;
        shell.MakeThickSolidByJoin(shape, opening, -thickness, 1e-5);
        if (!shell.IsDone()) throw std::runtime_error("No se pudo vaciar. Prueba un espesor menor");
        std::unique_ptr<FXShape> result(checked(shell.Shape()));
        const auto after = measure(result->shape);
        if (after.volume >= before.volume) throw std::runtime_error("El vaciado no retiró material");
        for (int i = 0; i < 3; ++i)
            if (after.min[i] < before.min[i] - 1e-4 || after.max[i] > before.max[i] + 1e-4)
                throw std::runtime_error("El vaciado excede los límites del cuerpo");
        return result.release();
    });
}

int fx_frame(const FXShape *base, uint32_t face, FXFrame *frame, FXError *error) {
    return guarded(error,[&] {
        if (!frame) throw std::runtime_error("Falta el plano");
        auto axes = faceAxes(base,face);
        auto xyz = [](const auto &p) { return FXVector{p.X(),p.Y(),p.Z()}; };
        *frame = {xyz(axes.Location()),xyz(axes.XDirection()),xyz(axes.YDirection())};
        return 1;
    });
}

FXShape *fx_relief(const FXShape *base, uint32_t face, const FXPoint *points, size_t count, const FXBore *bores, size_t holes,
                   double depth, int subtract, FXError *error) {
    return guarded(error,[&] {
        dimension(depth);
        auto axes = faceAxes(base,face);
        gp_Trsf placement;
        placement.SetDisplacement(gp_Ax3(),axes);
        auto profile = BRepBuilderAPI_Transform(polygonFace(0, points, count, bores, holes),placement,true).Shape();
        auto tool = BRepPrimAPI_MakePrism(profile,gp_Vec(axes.Direction())*(subtract ? -depth : depth)).Shape();
        if (subtract) return cut(shapeOf(base),tool);
        FXShape handle{tool};
        return fx_fuse(base,&handle,error);
    });
}

FXShape *fx_press(const FXShape *base, uint32_t face, double distance, FXError *error) {
    return guarded(error,[&] {
        dimension(std::abs(distance));
        auto direction = faceAxes(base,face).Direction();
        auto surface = selectedFace(shapeOf(base),face);
        auto tool = BRepPrimAPI_MakePrism(surface,gp_Vec(direction)*distance,true).Shape();
        if (distance < 0) return cut(shapeOf(base),tool);
        FXShape handle{tool};
        return fx_fuse(base,&handle,error);
    });
}

FXShape *fx_mirror(const FXShape *base, int plane, double offset, FXError *error) {
    return guarded(error,[&] {
        coordinate(offset);
        gp_Trsf t;
        t.SetMirror(gp_Ax2(point(plane,0,0,offset),normal(plane)));
        const auto &input = shapeOf(base);
        return checked(BRepBuilderAPI_Transform(input,t,true).Shape(),base->assembly);
    });
}

FXShape *fx_transform(const FXShape *base, double x, double y, double z, int axis, double degrees, FXError *error) {
    return guarded(error, [&] {
        coordinate(x); coordinate(y); coordinate(z);
        if (axis < 0 || axis > 2 || !std::isfinite(degrees))
            throw std::runtime_error("Eje o ángulo no válido");
        const auto &input = shapeOf(base);
        const auto b = measure(input);
        const gp_Pnt center((b.min[0]+b.max[0])/2, (b.min[1]+b.max[1])/2, (b.min[2]+b.max[2])/2);
        gp_Trsf motion;
        motion.SetRotation(gp_Ax1(center, normal(2-axis)), std::remainder(degrees, 360.0) * std::numbers::pi / 180);
        motion.SetTranslationPart(motion.TranslationPart() + gp_XYZ(x, y, z));
        return checked(BRepBuilderAPI_Transform(input, motion, true).Shape(),base->assembly);
    });
}
FXShape *fx_fuse(const FXShape *base, const FXShape *tool, FXError *error) {
    return guarded(error, [&] {
        BRepAlgoAPI_Fuse op(shapeOf(base), shapeOf(tool));
        if (!op.IsDone() || op.HasErrors()) throw std::runtime_error("Falló la unión");
        op.SimplifyResult();
        return checked(op.Shape());
    });
}
FXShape *fx_common(const FXShape *base, const FXShape *tool, FXError *error) {
    return guarded(error, [&] {
        BRepAlgoAPI_Common op(shapeOf(base), shapeOf(tool));
        if (!op.IsDone() || op.HasErrors()) throw std::runtime_error("Falló la intersección");
        return checked(op.Shape());
    });
}
FXShape *fx_cut(const FXShape *base, const FXShape *tool, FXError *error) {
    return guarded(error, [&] { return cut(shapeOf(base), shapeOf(tool)); });
}
FXShape *fx_hole(const FXShape *base, double u, double v, double diameter, int axis, FXError *error) {
    return guarded(error, [&] {
        coordinate(u); coordinate(v); dimension(diameter);
        const auto &input = shapeOf(base);
        const auto direction = normal(axis);
        const auto bounds = measure(input);
        const int component = 2 - axis;
        const double start = bounds.min[component] - 1;
        const double height = bounds.max[component] - start + 1;
        const gp_Ax2 placement(point(axis, u, v, start), direction);
        return cut(input, BRepPrimAPI_MakeCylinder(placement, diameter / 2, height).Shape());
    });
}
FXShape *fx_countersink(const FXShape *base, double u, double v, double diameter, double outer, int axis, FXError *error) {
    return guarded(error, [&] {
        dimension(outer); dimension(diameter);
        if (outer <= diameter) throw std::runtime_error("El avellanado debe superar el diámetro del agujero");
        std::unique_ptr<FXShape> hole(fx_hole(base,u,v,diameter,axis,error));
        if (!hole) return static_cast<FXShape *>(nullptr);
        const auto bounds = measure(shapeOf(base));
        const auto top = bounds.max[2-axis];
        const double depth = (outer-diameter)/2;
        if (depth >= top-bounds.min[2-axis]) throw std::runtime_error("Avellanado demasiado profundo");
        gp_Ax2 placement(point(axis,u,v,top-depth),normal(axis));
        auto tool = BRepPrimAPI_MakeCone(placement,diameter/2,outer/2+1,depth+1).Shape();
        return cut(hole->shape,tool);
    });
}
