#include "internal.hpp"
#include <BRepTools.hxx>
#include <BRep_Builder.hxx>
#include <STEPControl_Reader.hxx>
#include <STEPControl_Writer.hxx>
#include <StlAPI_Writer.hxx>

using namespace foxium;

FXShape *fx_import(const char *path, int brep, FXError *error) {
    return guarded(error, [&] {
        if (!path || !*path) throw std::runtime_error("Ruta vacía");
        if (brep) {
            BRep_Builder builder;
            TopoDS_Shape shape;
            if (!BRepTools::Read(shape, path, builder)) throw std::runtime_error("B-Rep ilegible");
            return checked(shape);
        }
        STEPControl_Reader reader;
        if (reader.ReadFile(path) != IFSelect_RetDone || reader.TransferRoots() == 0)
            throw std::runtime_error("STEP ilegible o sin geometría");
        return checked(reader.OneShape());
    });
}
int fx_export(const FXShape *handle, const char *path, int format, double deflection, FXError *error) {
    return guarded(error, [&] {
        const auto &shape = shapeOf(handle);
        if (!path || !*path) throw std::runtime_error("Ruta vacía");
        if (format == 0) {
            STEPControl_Writer writer;
            if (writer.Transfer(shape, STEPControl_AsIs) == IFSelect_RetDone &&
                writer.Write(path) == IFSelect_RetDone) return 1;
        } else if (format == 1) {
            triangulate(shape, deflection);
            StlAPI_Writer writer;
            writer.ASCIIMode() = false;
            if (writer.Write(shape, path)) return 1;
        } else if (format == 2 && BRepTools::Write(shape, path)) {
            return 1;
        }
        throw std::runtime_error("Falló la exportación");
    });
}
