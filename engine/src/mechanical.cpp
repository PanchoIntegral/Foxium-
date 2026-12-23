#include "internal.hpp"
#include <numbers>
#include <GeomAPI_Interpolate.hxx>
#include <Geom_BSplineCurve.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepLib.hxx>
#include <Geom_CylindricalSurface.hxx>
#include <Geom2d_TrimmedCurve.hxx>
#include <GC_MakeSegment2d.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <gp_Pln.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <BRepPrimAPI_MakeTorus.hxx>
#include <TopoDS_Compound.hxx>
#include <BRep_Builder.hxx>
#include <gp_Circ.hxx>
#include <cmath>
#include <memory>
#include <algorithm>

using namespace foxium;

FXShape *fx_bearing(double bore, double outer, double width, double ball, int count, FXError *error) {
    return guarded(error,[&] {
        dimension(bore); dimension(outer); dimension(width); dimension(ball);
        const double track = (bore+outer)/4, r = ball/2;
        if (count < 3 || count > 48 || ball >= width || ball*1.1 >= (outer-bore)/2 ||
            ball >= 2*track*std::sin(std::numbers::pi/count))
            throw std::runtime_error("Revisa el espacio entre aros, el ancho y la separación de las bolas");
        const double gap = 0.72*r;
        const gp_Ax2 axis(gp_Pnt(0,0,width/2),gp::DZ());
        auto groove = BRepPrimAPI_MakeTorus(axis,track,1.04*r).Shape();
        BRep_Builder builder;
        TopoDS_Compound assembly;
        builder.MakeCompound(assembly);
        auto race = [&](double inner, double outside) {
            std::unique_ptr<FXShape> ring(cut(BRepPrimAPI_MakeCylinder(outside,width).Shape(),
                                               BRepPrimAPI_MakeCylinder(inner,width).Shape()));
            std::unique_ptr<FXShape> grooved(cut(ring->shape,groove));
            builder.Add(assembly,grooved->shape);
        };
        race(bore/2,track-gap);
        race(track+gap,outer/2);
        for (int i=0; i<count; ++i) {
            double a = 2*std::numbers::pi*i/count;
            gp_Pnt center(track*std::cos(a),track*std::sin(a),width/2);
            builder.Add(assembly,BRepPrimAPI_MakeSphere(center,r).Shape());
        }
        return checked(assembly,true);
    });
}

FXShape *fx_gear(int teeth, double module, double thickness, double bore, FXError *error) {
    return guarded(error,[&] {
        dimension(thickness);
        if (teeth < 18 || teeth > 120 || !std::isfinite(module) || module < 0.2 || module > 10)
            throw std::runtime_error("Usa entre 18 y 120 dientes y módulo de 0.2 a 10 mm");
        const double alpha = std::numbers::pi / 9, step = 2*std::numbers::pi/teeth;
        const double pitch = module*teeth/2, base = pitch*std::cos(alpha);
        const double root = pitch-1.25*module, tip = pitch+module;
        if (!std::isfinite(bore) || bore < 0 || (bore > 0 && bore < 0.01) || bore >= 2*root-0.01)
            throw std::runtime_error("El agujero debe quedar dentro del diámetro de fondo");
        const double half = step/4 + std::tan(alpha)-alpha;
        auto parameter = [&](double r) { return std::sqrt(std::max(0., r*r/(base*base)-1)); };
        const double t0 = parameter(root), t1 = parameter(tip);
        auto angle = [&](double t) { return half - (t-std::atan(t)); };
        auto polar = [](double r, double a) { return gp_Pnt(r*std::cos(a),r*std::sin(a),0); };
        BRepBuilderAPI_MakeWire wire;
        auto arc = [&](double r, double a, double b) {
            GC_MakeArcOfCircle curve(polar(r,a),polar(r,(a+b)/2),polar(r,b));
            wire.Add(BRepBuilderAPI_MakeEdge(curve.Value()).Edge());
        };
        for (int tooth=0; tooth<teeth; ++tooth) {
            const double center = tooth*step;
            for (int side : {-1,1}) {
                // Interpolate each involute, traversing the second flank back towards the root.
                const int n = 17;
                Handle(NCollection_HArray1<gp_Pnt>) samples = new NCollection_HArray1<gp_Pnt>(1,n);
                for (int j=0; j<n; ++j) {
                    const double t = t0+(t1-t0)*j/(n-1);
                    samples->SetValue(side < 0 ? j+1 : n-j,polar(base*std::hypot(1.,t),center+side*angle(t)));
                }
                GeomAPI_Interpolate curve(samples,false,1e-8);
                curve.Perform();
                if (!curve.IsDone()) throw std::runtime_error("No se pudo interpolar el diente");
                const double a = center+side*angle(t0);
                if (side < 0 && root < base)
                    wire.Add(BRepBuilderAPI_MakeEdge(polar(root,a),polar(base,a)).Edge());
                wire.Add(BRepBuilderAPI_MakeEdge(curve.Curve()).Edge());
                if (side > 0 && root < base)
                    wire.Add(BRepBuilderAPI_MakeEdge(polar(base,a),polar(root,a)).Edge());
                if (side < 0) arc(tip,center-angle(t1),center+angle(t1));
            }
            arc(root,center+angle(t0),center+step-angle(t0));
        }
        BRepBuilderAPI_MakeFace face(gp_Pln(gp::XOY()),wire.Wire());
        if (bore > 0) {
            gp_Circ hole(gp_Ax2(gp::Origin(),gp::DZ().Reversed()),bore/2);
            face.Add(BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(hole).Edge()).Wire());
        }
        return prism(face.Face(),0,thickness);
    });
}

FXShape *fx_thread(double diameter, double pitch, double height, FXError *error) {
    return guarded(error,[&] {
        dimension(diameter); dimension(pitch); dimension(height);
        if (pitch > diameter/2 || height < pitch || height > 80*pitch)
            throw std::runtime_error("Usa de 1 a 80 vueltas y un paso de hasta medio diámetro");
        const double r = diameter/2, root = r - 0.54*pitch;
        // Sweep a truncated 60-degree groove past both ends of the stock.
        const double turns = height/pitch+2, tau = 2*std::numbers::pi;
        Handle(Geom_CylindricalSurface) surface = new Geom_CylindricalSurface(gp_Ax3(),root);
        BRepBuilderAPI_MakeWire helix;
        for (double i=0; i<turns; ++i) {
            auto uv = [&](double t) { return gp_Pnt2d(tau*t,pitch*(t-1)); };
            auto line = GC_MakeSegment2d(uv(i),uv(std::min(i+1,turns))).Value();
            auto edge = BRepBuilderAPI_MakeEdge(line,surface).Edge();
            if (!BRepLib::BuildCurve3d(edge)) throw std::runtime_error("No se pudo construir la hélice");
            helix.Add(edge);
        }
        const double inner = 0.10*pitch, outer = inner + 0.62*pitch/std::sqrt(3.0);
        auto tool = BRepBuilderAPI_MakePolygon(gp_Pnt(root,0,-pitch-inner),gp_Pnt(r+0.08*pitch,0,-pitch-outer),
                      gp_Pnt(r+0.08*pitch,0,-pitch+outer),gp_Pnt(root,0,-pitch+inner),true).Wire();
        BRepOffsetAPI_MakePipeShell groove(helix.Wire());
        groove.SetMode(gp::DZ());
        groove.Add(tool);
        groove.Build();
        if (!groove.IsDone() || !groove.MakeSolid()) throw std::runtime_error("No se pudo formar la rosca");
        return cut(BRepPrimAPI_MakeCylinder(r,height).Shape(),groove.Shape());
    });
}
