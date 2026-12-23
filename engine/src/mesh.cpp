#include "internal.hpp"
#include <BRepAdaptor_Surface.hxx>
#include <Poly_PolygonOnTriangulation.hxx>
#include <TopExp.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepTools.hxx>
#include <BRep_Tool.hxx>
#include <Poly_Triangulation.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <memory>
#include <vector>
#include <algorithm>

using namespace foxium;

namespace foxium {
void triangulate(const TopoDS_Shape &shape, double deflection) {
    dimension(deflection);
    BRepTools::Clean(shape);
    BRepMesh_IncrementalMesh mesh(shape, deflection, false, 0.2);
    if (!mesh.IsDone()) throw std::runtime_error("Falló el teselado");
    // OCCT may emit triangles with two coincident nodes at a sphere's poles.
    for (TopExp_Explorer it(shape,TopAbs_FACE); it.More(); it.Next()) {
        const auto &face = TopoDS::Face(it.Current());
        if (BRepAdaptor_Surface(face).GetType() != GeomAbs_Sphere) continue;
        TopLoc_Location location;
        auto triangles = BRep_Tool::Triangulation(face,location);
        if (triangles.IsNull()) throw std::runtime_error("Esfera sin teselar");
        int kept = 0;
        for (int i=1; i<=triangles->NbTriangles(); ++i) {
            int a,b,c;
            const auto triangle = triangles->Triangle(i);
            triangle.Get(a,b,c);
            const auto x = triangles->Node(a), y = triangles->Node(b), z = triangles->Node(c);
            if (x.IsEqual(y,1e-10) || y.IsEqual(z,1e-10) || z.IsEqual(x,1e-10)) continue;
            ++kept;
            if (kept != i) triangles->SetTriangle(kept,triangle);
        }
        if (!kept) throw std::runtime_error("Triangulación esférica vacía");
        if (kept != triangles->NbTriangles()) triangles->ResizeTriangles(kept,true);
    }
}
} // namespace foxium

int fx_mesh(const FXShape *handle, double deflection, FXMesh *result, FXError *error) {
    return guarded(error, [&] {
        if (!result) throw std::runtime_error("Falta el resultado");
        const auto &shape = shapeOf(handle);
        triangulate(shape, deflection);
        std::vector<FXVertex> vertices, lines;
        ShapeMap edges;
        TopExp::MapShapes(shape, TopAbs_EDGE, edges);
        std::vector<bool> drawn(edges.Extent() + 1);
        uint32_t faceId = 0, raceEnds[2]{};
        size_t triangleEnds[2]{}, lineEnds[2]{};
        if (handle->assembly) {
            TopExp_Explorer solids(shape,TopAbs_SOLID);
            uint32_t n = 0;
            for (int i=0; i<2 && solids.More(); ++i,solids.Next()) {
                for (TopExp_Explorer f(solids.Current(),TopAbs_FACE); f.More(); f.Next()) ++n;
                raceEnds[i] = n;
            }
        }
        for (TopExp_Explorer faces(shape, TopAbs_FACE); faces.More(); faces.Next(), ++faceId) {
            const auto &face = TopoDS::Face(faces.Current());
            TopLoc_Location location;
            const auto &mesh = BRep_Tool::Triangulation(face, location);
            if (mesh.IsNull()) throw std::runtime_error("Cara sin teselar");
            for (TopExp_Explorer it(face, TopAbs_EDGE); it.More(); it.Next()) {
                const auto &edge = TopoDS::Edge(it.Current());
                const uint32_t id = edges.FindIndex(edge);
                if (!id || drawn[id] || BRep_Tool::Degenerated(edge) || BRep_Tool::IsClosed(edge, face)) continue;
                const auto &polygon = BRep_Tool::PolygonOnTriangulation(edge, mesh, location);
                if (polygon.IsNull()) continue;
                drawn[id] = true;
                for (int i = 2; i <= polygon->NbNodes(); ++i) {
                    for (int j : {i-1, i}) {
                        const auto p = mesh->Node(polygon->Node(j)).Transformed(location.Transformation());
                        lines.push_back({float(p.X()), float(p.Y()), float(p.Z()), id});
                    }
                }
            }
            for (int i = 1; i <= mesh->NbTriangles(); ++i) {
                int a, b, c;
                mesh->Triangle(i).Get(a, b, c);
                if (face.Orientation() == TopAbs_REVERSED) std::swap(b, c);
                for (int index : {a, b, c}) {
                    const auto p = mesh->Node(index).Transformed(location.Transformation());
                    vertices.push_back({float(p.X()), float(p.Y()), float(p.Z()), faceId});
                }
            }
            for (int i=0; i<2; ++i) {
                if (faceId+1 == raceEnds[i]) {
                    triangleEnds[i] = vertices.size();
                    lineEnds[i] = lines.size();
                }
            }
        }
        if (vertices.empty()) throw std::runtime_error("Malla vacía");
        auto buffer = std::make_unique<FXVertex[]>(vertices.size());
        std::copy(vertices.begin(), vertices.end(), buffer.get());
        auto outlines = std::make_unique<FXVertex[]>(lines.size());
        std::copy(lines.begin(), lines.end(), outlines.get());
        *result = {buffer.release(), vertices.size(), outlines.release(), lines.size(),
                   triangleEnds[0],triangleEnds[1],lineEnds[0],lineEnds[1]};
        return 1;
    });
}

void fx_free_mesh(FXMesh mesh) { delete[] mesh.vertices; delete[] mesh.lines; }
