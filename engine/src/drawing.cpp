#include "internal.hpp"
#include <BRepAdaptor_Curve.hxx>
#include <BRepAlgoAPI_Section.hxx>
#include <GCPnts_QuasiUniformDeflection.hxx>
#include <HLRBRep_Algo.hxx>
#include <HLRBRep_HLRToShape.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <gp_Pln.hxx>
#include <vector>
#include <memory>
#include <numbers>
#include <gp_Circ.hxx>

using namespace foxium;

int fx_drawing(const FXShape *handle, int view, double y, FXDrawing *out, FXError *error) {
    if (out) *out = {};
    return guarded(error, [&] {
        if (!out || view < 0 || view > 3) throw std::runtime_error("Vista inválida");
        const auto &shape = shapeOf(handle);
        std::vector<FXLine> lines;
        std::vector<FXCircle> circles;
        auto append = [&](const TopoDS_Shape &edges, int hidden) {
            if (edges.IsNull()) return;
            for (TopExp_Explorer it(edges, TopAbs_EDGE); it.More(); it.Next()) {
                BRepAdaptor_Curve curve(TopoDS::Edge(it.Current()));
                // Keep sections segmented for the scanline hatch and partial arcs for occlusion.
                if (view != 3 && !hidden && curve.GetType() == GeomAbs_Circle &&
                    std::abs(curve.LastParameter()-curve.FirstParameter()-2*std::numbers::pi) < 1e-9) {
                    const auto circle = curve.Circle();
                    if (circles.size() >= 250000) throw std::runtime_error("Demasiados círculos");
                    circles.push_back({circle.Location().X(), circle.Location().Y(), circle.Radius()});
                    continue;
                }
                GCPnts_QuasiUniformDeflection points(curve, 0.01, GeomAbs_C0);
                if (!points.IsDone()) throw std::runtime_error("No se pudo trazar una curva");
                auto ordinate = [&](const gp_Pnt &p) { return view == 3 ? p.Z() : p.Y(); };
                for (int i = 2; i <= points.NbPoints(); ++i) {
                    auto a = points.Value(i-1), b = points.Value(i);
                    if (a.Distance(b) < 1e-9) continue;
                    if (lines.size() >= 250000) throw std::runtime_error("Vista demasiado compleja");
                    lines.push_back({a.X(), ordinate(a), b.X(), ordinate(b), hidden});
                }
            }
        };
        if (view == 3) {
            coordinate(y);
            const auto bounds = measure(shape);
            if (y <= bounds.min[1] || y >= bounds.max[1])
                throw std::runtime_error("Elige una Y interior a la pieza");
            BRepAlgoAPI_Section cut(shape, gp_Pln(gp_Pnt(0,y,0), gp::DY()), false);
            cut.Build();
            if (!cut.IsDone()) throw std::runtime_error("No se pudo calcular la sección");
            append(cut.Shape(), 0);
        } else {
            gp_Ax2 axes(gp::Origin(), view == 0 ? gp::DZ() : view == 1 ? gp::DY().Reversed() : gp::DX(),
                        view == 2 ? gp::DY() : gp::DX());
            occ::handle<HLRBRep_Algo> algo = new HLRBRep_Algo;
            algo->Add(shape);
            algo->Projector(HLRAlgo_Projector(axes));
            algo->Update();
            algo->Hide();
            HLRBRep_HLRToShape result(algo);
            append(result.VCompound(), 0);
            append(result.OutLineVCompound(), 0);
            append(result.HCompound(), 1);
            append(result.OutLineHCompound(), 1);
        }
        if (lines.empty() && circles.empty()) throw std::runtime_error("La vista no contiene geometría");
        auto buffer = std::make_unique<FXCircle[]>(circles.size());
        std::copy(circles.begin(), circles.end(), buffer.get());
        out->lines = new FXLine[lines.size()];
        out->circles = buffer.release();
        out->circleCount = circles.size();
        std::copy(lines.begin(), lines.end(), out->lines);
        out->count = lines.size();
        return 1;
    });
}

void fx_free_drawing(FXDrawing *out) {
    if (out) { delete[] out->lines; delete[] out->circles; *out = {}; }
}
