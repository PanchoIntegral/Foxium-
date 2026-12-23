#include "foxium.h"
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <iostream>
#include <limits>
#include <memory>
#include <numbers>
#include <unistd.h>

using Shape = std::unique_ptr<FXShape, decltype(&fx_free_shape)>;
FXError error{};
void check(bool condition, const char *message) {
    if (!condition) {
        std::cerr << message << ": " << error.message << '\n';
        std::exit(1);
    }
}
double volume(const FXShape *shape) {
    FXMeasure result{};
    check(fx_measure(shape, &result, &error), "measurement");
    return result.volume;
}
int main(int argc, char **argv) {
    Shape bearing(fx_bearing(8,22,7,4,7,&error),fx_free_shape);
    check(bool(bearing),"bearing");
    Shape shifted(fx_transform(bearing.get(),12,0,2,1,90,&error),fx_free_shape);
    check(bool(shifted) && std::abs(volume(bearing.get())-volume(shifted.get()))<0.01,"bearing motion");
    FXMesh races{};
    check(fx_mesh(shifted.get(),0.05,&races,&error), "transformed bearing mesh");
    check(races.innerEnd > 0 && races.innerEnd < races.outerEnd && races.outerEnd < races.count &&
          races.innerEnd % 3 == 0 && races.outerEnd % 3 == 0, "bearing triangle ranges");
    check(races.innerLineEnd > 0 && races.innerLineEnd < races.outerLineEnd &&
          races.outerLineEnd <= races.lineCount && races.innerLineEnd % 2 == 0 &&
          races.outerLineEnd % 2 == 0, "bearing edge ranges");
    fx_free_mesh(races);
    check(!fx_bearing(8,22,7,4,20,&error),"overlapping balls");
    check(!fx_bearing(8,22,7,7,3,&error),"insufficient race thickness");
    check(!fx_gear(17,1,6,0,&error),"gear tooth limit");
    check(!fx_gear(20,1,6,18,&error),"gear bore limit");
    for (int n : {18,24,48,120}) {
        Shape gear(fx_gear(n,1,6,5,&error),fx_free_shape);
        check(bool(gear),"gear shape");
        double area = volume(gear.get())/6 + 6.25*std::numbers::pi;
        check(area > std::numbers::pi*std::pow(n/2.0-1.25,2) &&
              area < std::numbers::pi*std::pow(n/2.0+1,2),"gear volume");
    }
    Shape box(fx_box(60,40,10,&error), fx_free_shape);
    check(std::abs(volume(box.get()) - 24000) < 0.024, "reference box");
    Shape plate(fx_hole(box.get(),30,20,8,0,&error), fx_free_shape);
    const double expected = 24000 - 160 * std::numbers::pi;
    check(std::abs(volume(plate.get()) - expected) < 0.024, "reference plate");
    check(!fx_hole(box.get(),80,90,8,0,&error), "non-intersecting cut");
    check(!fx_box(std::numeric_limits<double>::quiet_NaN(),40,10,&error), "non-finite input");
    const FXPoint profile[] = {{0,0},{60,0},{60,10},{20,10},{20,40},{0,40}};
    const FXPoint rectangle[] = {{-10,-10},{10,-10},{10,10},{-10,10}};
    const FXBore outside{20,20,1}, edgeBore{9,0,2}, center{0,0,5};
    check(!fx_validate_polygon(0,rectangle,4,&outside,1,&error), "exterior opening");
    check(!fx_validate_polygon(0,rectangle,4,&edgeBore,1,&error), "intersecting opening");
    for (int plane : {0,1,2}) {
        Shape ring(fx_extrude_polygon(plane,rectangle,4,&center,1,2,&error),fx_free_shape);
        check(std::abs(volume(ring.get())-800+50*std::numbers::pi)<0.001,"profile opening");
        Shape ellipse(fx_ellipse(plane,0,0,5,10,3,&error),fx_free_shape);
        check(std::abs(volume(ellipse.get())-150*std::numbers::pi)<0.001,"ellipse");
    }
    Shape loft(fx_loft(0,rectangle,4,rectangle,4,10,&error),fx_free_shape);
    check(bool(loft),"loft");
    check(std::abs(volume(loft.get())-4000)<0.001,"loft");
    Shape sweep(fx_sweep(0,rectangle,3,1,&error),fx_free_shape);
    check(bool(sweep),"sweep");
    check(std::abs(volume(sweep.get())-40*std::numbers::pi)<0.01,"sweep");
    Shape thread(fx_thread(6,1,10,&error),fx_free_shape);
    check(bool(thread),"thread");
    check(volume(thread.get())>190 && volume(thread.get())<280,"thread");
    for (auto [d,p] : {std::pair{3.,0.5}, {4.,0.7}, {5.,0.8}, {6.,1.}, {8.,1.25}, {10.,1.5}}) {
        Shape screw(fx_thread(d,p,16,&error),fx_free_shape);
        check(bool(screw),"metric thread");
        check(volume(screw.get()) < 4*d*d*std::numbers::pi,"groove removed");
    }
    check(!fx_thread(6,0,10,&error),"invalid pitch");
    const FXPoint crossed[] = {{0,0},{25,20},{0,20},{20,0}};
    const FXPoint flat[] = {{0,0},{1,0},{2,0}};
    check(!fx_validate_polygon(0,crossed,4,nullptr,0,&error), "crossed polygon");
    check(!fx_validate_polygon(0,flat,3,nullptr,0,&error), "flat polygon");
    check(!fx_validate_polygon(0,profile,2,nullptr,0,&error), "incomplete polygon");
    for (int plane : {0, 1, 2}) {
        check(fx_validate_polygon(plane,profile,6,nullptr,0,&error), "concave polygon");
        Shape bracket(fx_extrude_polygon(plane,profile,6,nullptr,0,5,&error), fx_free_shape);
        check(std::abs(volume(bracket.get()) - 6000) < 0.01, "L profile");
        Shape extrusion(fx_extrude(plane,0,0,0,60,40,10,&error), fx_free_shape);
        check(std::abs(volume(extrusion.get()) - 24000) < 0.024, "extrusion");
    }
    Shape moved(fx_transform(box.get(), 30, 0, 0, 2, 0, &error), fx_free_shape);
    Shape joined(fx_fuse(box.get(), moved.get(), &error), fx_free_shape);
    Shape overlap(fx_common(box.get(), moved.get(), &error), fx_free_shape);
    check(std::abs(volume(joined.get()) - 36000) < 0.01, "union");
    check(std::abs(volume(overlap.get()) - 12000) < 0.01, "intersection");
    Shape rotated(fx_transform(box.get(), 3, -4, 5, 2, 90, &error), fx_free_shape);
    FXMeasure b{};
    check(fx_measure(rotated.get(), &b, &error) && std::abs(b.min[0]-13) < 1e-5 &&
          std::abs(b.min[1]+14) < 1e-5 && std::abs(b.max[2]-15) < 1e-5, "rotation before translation");
    Shape far(fx_transform(box.get(), 100, 0, 0, 0, 0, &error), fx_free_shape);
    check(!fx_fuse(box.get(), far.get(), &error) && !fx_common(box.get(), far.get(), &error), "disjoint");
    check(!fx_transform(box.get(), 0, 0, 0, 3, 90, &error), "invalid axis");
    FXMesh mesh{};
    check(fx_mesh(box.get(),0.05,&mesh,&error) && mesh.lineCount == 24, "twelve box edges");
    uint32_t top = 0, vertical = 0;
    for (size_t i = 0; i < mesh.count; i += 3) {
        const auto *v = mesh.vertices + i;
        if (v[0].z == 10 && v[1].z == 10 && v[2].z == 10) top = v[0].face + 1;
    }
    for (size_t i = 0; i < mesh.lineCount; i += 2)
        if (mesh.lines[i].z != mesh.lines[i+1].z) vertical = mesh.lines[i].face;
    fx_free_mesh(mesh);
    check(top && vertical, "mesh selectors");
    FXFrame frame{};
    check(fx_frame(box.get(),top,&frame,&error) && std::abs(frame.origin.z-10)<1e-6, "top face frame");
    Shape boss(fx_relief(box.get(),top,rectangle,4,nullptr,0,2,0,&error),fx_free_shape);
    check(std::abs(volume(boss.get())-24800)<0.01, "mesh selection to raised profile");
    Shape fillet(fx_edges(box.get(),0,vertical,0,2,&error), fx_free_shape);
    check(std::abs(volume(fillet.get()) - (24000 - 10*(4-std::numbers::pi))) < 0.01, "single fillet");
    Shape bevel(fx_edges(box.get(),0,vertical,1,2,&error), fx_free_shape);
    check(std::abs(volume(bevel.get()) - 23980) < 0.01, "single chamfer");
    Shape rim(fx_edges(box.get(),top,0,1,1,&error), fx_free_shape);
    check(volume(rim.get()) < 23910 && volume(rim.get()) > 23900, "rim chamfer");
    Shape rounded(fx_edges(box.get(),0,0,0,1,&error), fx_free_shape);
    check(volume(rounded.get()) < volume(fillet.get()), "all edges");
    Shape shell(fx_shell(box.get(),top,2,&error), fx_free_shape);
    check(std::abs(volume(shell.get()) - (24000 - 56*36*8)) < 0.01, "open shell");
    check(!fx_shell(box.get(),top,10,&error) && !fx_shell(box.get(),0,1,&error), "invalid shell");
    check(!fx_edges(box.get(),0,100,0,1,&error) && !fx_edges(box.get(),top,0,1,-1,&error), "bad edge");
    check(fx_mesh(plate.get(),0.05,&mesh,&error) && mesh.count > 36 && mesh.count % 3 == 0, "mesh");
    fx_free_mesh(mesh);
    auto temp = std::filesystem::temp_directory_path() / "foxium-XXXXXX";
    auto path = temp.string();
    check(mkdtemp(path.data()) != nullptr, "temporary directory");
    auto output = argc == 2 ? std::filesystem::path(argv[1]) : std::filesystem::path(path);
    std::filesystem::create_directories(output);
    auto step = (output / "plate.step").string();
    auto stl = (output / "plate.stl").string();
    auto brep = (output / "plate.brep").string();
    check(fx_export(plate.get(),step.c_str(),0,0.05,&error), "STEP write");
    check(fx_export(plate.get(),stl.c_str(),1,0.05,&error), "STL write");
    check(fx_export(plate.get(),brep.c_str(),2,0.05,&error), "B-Rep write");
    for (int kind : {0, 1}) {
        Shape reopened(fx_import(kind ? brep.c_str() : step.c_str(),kind,&error), fx_free_shape);
        check(std::abs(volume(reopened.get()) - expected) < 0.024, "round trip");
    }
    std::cout << "Plate volume: " << volume(plate.get()) << " mm³\n";
    std::filesystem::remove_all(path);
}
