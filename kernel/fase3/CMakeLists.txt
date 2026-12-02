cmake_minimum_required(VERSION 3.18)
project(button_driver_fase3 LANGUAGES C)

include(../../cmake/ModuloKernel.cmake)
agregar_modulo(modulo src)

add_executable(app_fase3 ../../app/fase_3.c)
target_compile_options(app_fase3 PRIVATE -Wall -Wextra)
