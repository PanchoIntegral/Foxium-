#include "internal.hpp"
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <Geom_BSplineSurface.hxx>
#include <NCollection_Array1.hxx>
#include <NCollection_Array2.hxx>
#include <algorithm>

using namespace foxium;

struct FXSurface { TopoDS_Face face; };

namespace {
struct Basis {
    int degree;
    NCollection_Array1<double> knots;
    NCollection_Array1<int> multiplicities;
    // Clamped and uniform: the surface reaches the border points. Cubic when there are enough.
    explicit Basis(int count) : degree(std::min(3, count-1)), knots(1, count-degree+1),
                                multiplicities(1, count-degree+1) {
        for (int i = 1; i <= knots.Length(); ++i) knots(i) = i-1;
        multiplicities.Init(1);
        multiplicities.ChangeFirst() = multiplicities.ChangeLast() = degree+1;
    }
};
} // namespace

FXSurface *fx_surface(const FXVector *points, size_t rows, size_t columns, FXError *error) {
    return guarded(error, [&] {
        if (!points) throw std::runtime_error("Faltan los puntos de control");
        if (rows < 2 || rows > 16 || columns < 2 || columns > 16)
            throw std::runtime_error("La red debe tener entre 2 y 16 puntos por lado");
        const int m = int(rows), n = int(columns);
        NCollection_Array2<gp_Pnt> poles(1, m, 1, n);
        for (int i = 0; i < m; ++i) for (int j = 0; j < n; ++j) {
            const auto &p = points[i*n+j];
            coordinate(p.x); coordinate(p.y); coordinate(p.z);
            poles(i+1, j+1) = gp_Pnt(p.x, p.y, p.z);
        }
        const auto degenerate = [] { throw std::runtime_error("La red de control es degenerada"); };
        for (int i = 1; i <= m; ++i) for (int j = 1; j <= n; ++j) {
            const auto &p = poles(i, j);
            if (i < m && p.Distance(poles(i+1, j)) < 0.001) degenerate();
            if (j < n && p.Distance(poles(i, j+1)) < 0.001) degenerate();
            // Parallel diagonals: the cell collapses to a line or folds onto itself.
            if (i < m && j < n && gp_Vec(p, poles(i+1, j+1)).Crossed(gp_Vec(poles(i+1, j), poles(i, j+1))).Magnitude() < 1e-6)
                degenerate();
        }
        const Basis u(m), v(n);
        const occ::handle<Geom_Surface> surface = new Geom_BSplineSurface(
            poles, u.knots, v.knots, u.multiplicities, v.multiplicities, u.degree, v.degree);
        BRepBuilderAPI_MakeFace face(surface, 1e-7);
        if (!face.IsDone() || !BRepCheck_Analyzer(face.Face()).IsValid())
            throw std::runtime_error("La superficie no es válida");
        return new FXSurface{face.Face()};
    });
}

int fx_surface_mesh(const FXSurface *surface, double deflection, FXMesh *result, FXError *error) {
    return guarded(error, [&] {
        if (!surface) throw std::runtime_error("Falta la superficie");
        const FXShape shape{surface->face}; // never leaves this call
        return fx_mesh(&shape, deflection, result, error);
    });
}

void fx_free_surface(FXSurface *surface) { delete surface; }
