#include "foxium.h"
#include <cstdlib>
#include <iostream>
#include <limits>

void check(bool condition, const char *message) {
    if (!condition) {
        std::cerr << message << '\n';
        std::exit(1);
    }
}

int main() {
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
