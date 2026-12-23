#include "foxium.h"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <limits>

void check(bool condition, const char *message) {
    if (!condition) {
        std::cerr << message << '\n';
        std::exit(1);
    }
}

void checkSurface() {
    FXError error{};
    FXMesh mesh{};
    FXVector net[256];
    const auto fill = [&](int rows, int columns, double slope) {
        for (int i = 0; i < rows; ++i) for (int j = 0; j < columns; ++j) net[i*columns+j] = {j*10.0, i*10.0, slope*(i+j)};
    };
    // Flat and inclined coplanar nets, across the degree and size limits.
    for (int rows : {2,3,4,16}) for (int columns : {2,5,16}) for (double slope : {0.0,7.0}) {
        fill(rows,columns,slope);
        auto surface = fx_surface(net,rows,columns,&error);
        check(surface && !error.message[0], "coplanar net");
        check(fx_surface_mesh(surface,0.05,&mesh,&error) && mesh.count && mesh.count%3 == 0 && mesh.lineCount, "surface mesh");
        for (size_t i = 0; i < mesh.count; ++i) {
            const auto &p = mesh.vertices[i];
            check(std::abs(p.z - slope*(p.x+p.y)/10) < 1e-4, "coplanar net must stay flat");
        }
        fx_free_mesh(mesh);
        fx_free_surface(surface);
    }
    fill(4,4,0);
    net[5].z = 10; // Bernstein: peak 10 * (4/9)^2, border unchanged
    auto surface = fx_surface(net,4,4,&error);
    check(surface && fx_surface_mesh(surface,0.01,&mesh,&error), "raised point");
    float peak = 0;
    for (size_t i = 0; i < mesh.count; ++i) peak = std::max(peak,mesh.vertices[i].z);
    check(std::abs(peak - 160.0/81) < 0.05, "raised point height");
    for (size_t i = 0; i < mesh.lineCount; ++i) check(std::abs(mesh.lines[i].z) < 1e-5, "border must not move");
    fx_free_mesh(mesh);
    check(!fx_surface_mesh(surface,0,&mesh,&error) && error.message[0], "zero deflection");
    check(!fx_surface_mesh(surface,0.05,nullptr,&error) && error.message[0], "missing mesh output");
    fx_free_surface(surface);
    fx_free_surface(nullptr);
    check(!fx_surface_mesh(nullptr,0.05,&mesh,&error) && error.message[0], "missing surface");
    check(!fx_surface(nullptr,4,4,&error) && error.message[0], "missing control points");
    for (size_t side : {size_t(0),size_t(1),size_t(17),std::numeric_limits<size_t>::max()})
        check(!fx_surface(net,side,4,&error) && !fx_surface(net,4,side,&error) && error.message[0], "net size");
    for (double bad : {double(NAN),double(INFINITY),-double(INFINITY),10001.0}) for (double FXVector::*axis : {&FXVector::x,&FXVector::y,&FXVector::z}) {
        fill(4,4,0);
        net[10].*axis = bad;
        check(!fx_surface(net,4,4,&error) && error.message[0], "invalid coordinate");
    }
    for (auto &p : net) p = {1,2,3};
    check(!fx_surface(net,4,4,&error) && error.message[0], "coincident points");
    for (int i = 0; i < 16; ++i) net[i] = {i*1.0,i*2.0,i*3.0};
    check(!fx_surface(net,4,4,&error) && error.message[0], "collinear points");
    fill(4,4,0);
    std::copy(net,net+4,net+4);
    check(!fx_surface(net,4,4,&error) && error.message[0], "repeated row");
}

int main() {
    checkSurface();
    FXError error{};
    const FXPoint path[] = {{0,0,0}, {1,0,0}};
    check(!fx_validate_path(0,path,1,&error) && error.message[0], "short path");
    check(fx_validate_path(0,path,2,&error) && !error.message[0], "valid path clears error");
    check(!fx_validate_path(3,path,2,&error), "invalid plane");
    check(!fx_validate_path(0,nullptr,2,nullptr), "missing path without error buffer");

    FXPoint arc[] = {{0,0,1}, {10,0,0}};
    check(fx_validate_path(0,arc,2,&error), "semicircle");
    arc[0].bulge = 1.01;
    check(!fx_validate_path(0,arc,2,&error), "excessive bulge");
    arc[0].bulge = std::numeric_limits<double>::infinity();
    check(!fx_validate_path(0,arc,2,&error), "non-finite bulge");

    FXMeasure measure{};
    check(!fx_measure(nullptr,&measure,&error) && error.message[0], "missing shape");
    check(!fx_box(0.0009,1,1,&error), "below minimum dimension");
    check(!fx_box(1,10001,1,&error), "above maximum dimension");
    auto box = fx_box(0.001,1,10000,&error);
    check(box && !error.message[0], "inclusive dimension limits");
    check(!fx_measure(box,nullptr,&error), "missing measurement output");
    fx_free_shape(box);
}
