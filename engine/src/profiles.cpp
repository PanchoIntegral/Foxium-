#include "internal.hpp"
#include <BRepBuilderAPI_Transform.hxx>
#include <numbers>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <gp_Pln.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepTools.hxx>
#include <Bnd_Box.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <gp_Circ.hxx>
#include <gp_Elips.hxx>
#include <cmath>
#include <algorithm>

using namespace foxium;

namespace  {
TopoDS_Wire profileWire(int plane, const FXPoint *points, size_t count, bool closed) {
    if (!points || count < (closed ? 3 : 2) || count > 128)
        throw std::runtime_error("El perfil necesita entre 3 y 128 vértices");
    BRepBuilderAPI_MakeWire wire;
    for (size_t i = 0; i < count; ++i) {
        const auto &p = points[i];
        coordinate(p.u); coordinate(p.v);
        for (size_t j = 0; j < i; ++j)
            if (std::hypot(p.u - points[j].u, p.v - points[j].v) < 0.001)
                throw std::runtime_error("Dos vértices coinciden o están a menos de 0.001 mm");
        if (!closed && i+1 == count) break;
        const auto &q = points[(i+1)%count];
        coordinate(q.u); coordinate(q.v);
        if (!std::isfinite(p.bulge) || std::abs(p.bulge)>1)
            throw std::runtime_error("Arco fuera de rango");
        auto a = point(plane,p.u,p.v), b = point(plane,q.u,q.v);
        if (a.Distance(b)<0.001) throw std::runtime_error("Segmento demasiado corto");
        if (p.bulge == 0) wire.Add(BRepBuilderAPI_MakeEdge(a,b).Edge());
        else {
            auto mid = point(plane,(p.u+q.u+(q.v-p.v)*p.bulge)/2,
                                    (p.v+q.v-(q.u-p.u)*p.bulge)/2);
            GC_MakeArcOfCircle arc(a,mid,b);
            if (!arc.IsDone()) throw std::runtime_error("Arco no válido");
            wire.Add(BRepBuilderAPI_MakeEdge(arc.Value()).Edge());
        }
        if (!wire.IsDone()) throw std::runtime_error("Contorno discontinuo");
    }
    if (!wire.IsDone()) throw std::runtime_error("No se pudo cerrar el perfil");
    return wire.Wire();
}
}

namespace foxium {
TopoDS_Face polygonFace(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes) {
    BRepBuilderAPI_MakeFace face(profileWire(plane,points,count,true), true);
    if (!face.IsDone() || !BRepCheck_Analyzer(face.Face()).IsValid())
        throw std::runtime_error("Revisa el contorno. No puede cruzarse, solaparse ni tener área nula");
    if (!holes) return face.Face();
    if (!bores || holes>32) throw std::runtime_error("Máximo de 32 huecos");
    auto axis = BRepAdaptor_Surface(face.Face()).Plane().Axis().Direction();
    BRepBuilderAPI_MakeFace ring(face.Face());
    for (size_t i=0; i<holes; ++i) {
        auto bore = bores[i];
        dimension(bore.radius); coordinate(bore.u); coordinate(bore.v);
        for (size_t j=0; j<i; ++j)
            if (std::hypot(bores[j].u-bore.u,bores[j].v-bore.v) <= bore.radius+bores[j].radius)
                throw std::runtime_error("Los huecos no pueden tocarse ni solaparse");
        auto center = point(plane,bore.u,bore.v);
        gp_Circ circle(gp_Ax2(center,axis.Reversed()),bore.radius);
        auto inner = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(circle).Edge()).Wire();
        ring.Add(inner);
    }
    if (!ring.IsDone() || !BRepCheck_Analyzer(ring.Face()).IsValid())
        throw std::runtime_error("El hueco debe quedar dentro del perfil sin tocar el borde");
    return ring.Face();
}

FXShape *prism(const TopoDS_Face &face, int plane, double height) {
    dimension(height);
    gp_Vec displacement(normal(plane));
    displacement *= height;
    return checked(BRepPrimAPI_MakePrism(face, displacement).Shape());
}
} // namespace foxium

int fx_validate_path(int plane, const FXPoint *path, size_t count, FXError *error) {
    return guarded(error,[&] {
        profileWire(plane,path,count,false);
        return 1;
    });
}

int fx_validate_polygon(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, FXError *error) {
    return guarded(error, [&] {
        polygonFace(plane, points, count, bores, holes);
        return 1;
    });
}

FXShape *fx_extrude_polygon(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double height, FXError *error) {
    return guarded(error, [&] { return prism(polygonFace(plane, points, count, bores, holes), plane, height); });
}

FXShape *fx_ellipse(int plane, double u, double v, double ru, double rv, double height, FXError *error) {
    return guarded(error,[&] {
        coordinate(u); coordinate(v); dimension(ru); dimension(rv);
        auto major = ru >= rv ? point(plane,1,0) : point(plane,0,1);
        gp_Ax2 axes(point(plane,u,v),normal(plane),gp_Dir(major.XYZ()));
        gp_Elips curve(axes,std::max(ru,rv),std::min(ru,rv));
        auto wire = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(curve).Edge()).Wire();
        return prism(BRepBuilderAPI_MakeFace(wire).Face(),plane,height);
    });
}

FXShape *fx_extrude(int plane, int circle, double u, double v,
                    double width, double length, double height, FXError *error) {
    return guarded(error, [&] {
        coordinate(u); coordinate(v); dimension(width);
        TopoDS_Wire wire;
        if (circle) {
            const gp_Circ curve(gp_Ax2(point(plane, u, v), normal(plane)), width);
            wire = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(curve).Edge()).Wire();
        } else {
            dimension(length);
            BRepBuilderAPI_MakePolygon polygon(point(plane,u,v), point(plane,u+width,v),
                                                point(plane,u+width,v+length),
                                                point(plane,u,v+length), true);
            wire = polygon.Wire();
        }
        return prism(BRepBuilderAPI_MakeFace(wire).Face(), plane, height);
    });
}

FXShape *fx_revolve(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double degrees, FXError *error) {
    return guarded(error,[&] {
        if (!std::isfinite(degrees) || degrees<0.01 || degrees>360)
            throw std::runtime_error("El ángulo debe estar entre 0.01 y 360 grados");
        auto face = polygonFace(plane, points, count, bores, holes);
        Bnd_Box bounds;
        BRepBndLib::AddOptimal(face,bounds,false,false);
        double x,y,z,X,Y,Z;
        bounds.Get(x,y,z,X,Y,Z);
        if ((plane==2 ? y : x)<-1e-6) throw std::runtime_error("Dibuja el perfil a la derecha del eje V");
        gp_Ax1 axis(gp::Origin(),plane==0 ? gp::DY() : gp::DZ());
        return checked(BRepPrimAPI_MakeRevol(face,axis,degrees*std::numbers::pi/180).Shape());
    });
}

FXShape *fx_loft(int plane, const FXPoint *a, size_t na, const FXPoint *b, size_t nb, double height, FXError *error) {
    return guarded(error,[&] {
        dimension(height);
        auto first = BRepTools::OuterWire(polygonFace(plane,a,na,nullptr,0));
        auto last = BRepTools::OuterWire(polygonFace(plane,b,nb,nullptr,0));
        gp_Trsf shift;
        shift.SetTranslation(gp_Vec(normal(plane))*height);
        BRepOffsetAPI_ThruSections loft(true,true);
        loft.AddWire(first);
        loft.AddWire(TopoDS::Wire(BRepBuilderAPI_Transform(last,shift,true).Shape()));
        loft.Build();
        if (!loft.IsDone()) throw std::runtime_error("Los perfiles no admiten esta transición");
        return checked(loft.Shape());
    });
}

FXShape *fx_sweep(int plane, const FXPoint *path, size_t count, double radius, FXError *error) {
    return guarded(error,[&] {
        dimension(radius);
        auto spine = profileWire(plane,path,count,false);
        TopExp_Explorer edges(spine,TopAbs_EDGE);
        BRepAdaptor_Curve start(TopoDS::Edge(edges.Current()));
        gp_Pnt origin;
        gp_Vec tangent;
        start.D1(start.FirstParameter(),origin,tangent);
        gp_Circ circle(gp_Ax2(origin,gp_Dir(tangent)),radius);
        auto section = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(circle).Edge()).Wire();
        BRepOffsetAPI_MakePipeShell sweep(spine);
        sweep.SetTransitionMode(BRepBuilderAPI_RightCorner);
        sweep.Add(section);
        sweep.Build();
        if (!sweep.IsDone() || !sweep.MakeSolid()) throw std::runtime_error("Reduce el radio del barrido o suaviza la trayectoria");
        return checked(sweep.Shape());
    });
}
