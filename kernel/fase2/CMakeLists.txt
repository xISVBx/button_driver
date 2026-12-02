cmake_minimum_required(VERSION 3.18)
project(button_driver_fase2 LANGUAGES C)

include(../../cmake/ModuloKernel.cmake)
agregar_modulo(modulo src)

add_executable(app_fase2 ../../app/fase_2.c)
target_compile_options(app_fase2 PRIVATE -Wall -Wextra)
