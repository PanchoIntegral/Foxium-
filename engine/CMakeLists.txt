cmake_minimum_required(VERSION 3.25)
project(FoxiumEngine LANGUAGES CXX)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
find_package(OpenCASCADE REQUIRED)
add_library(FoxiumEngine STATIC
    src/engine.cpp
    src/profiles.cpp
    src/operations.cpp
    src/mechanical.cpp
    src/mesh.cpp
    src/io.cpp
    src/drawing.cpp
    src/surfaces.cpp
)
target_compile_features(FoxiumEngine PUBLIC cxx_std_20)
target_include_directories(FoxiumEngine PUBLIC include PRIVATE "${OpenCASCADE_INCLUDE_DIR}")
target_link_libraries(FoxiumEngine PUBLIC TKHLR TKGeomAlgo TKPrim TKBO TKFillet TKOffset TKMesh TKDESTEP TKDESTL)
include(CTest)
if(BUILD_TESTING)
    add_executable(foxium-unit tests/unit.cpp)
    target_link_libraries(foxium-unit PRIVATE FoxiumEngine)
    add_test(NAME engine-unit COMMAND foxium-unit)

    add_executable(foxium-check tests/check.cpp)
    target_link_libraries(foxium-check PRIVATE FoxiumEngine)
    add_test(NAME engine COMMAND foxium-check)
endif()
