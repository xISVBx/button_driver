find_program(KERNEL_MAKE NAMES gmake make REQUIRED)
set(KDIR "/lib/modules/${CMAKE_HOST_SYSTEM_VERSION}/build" CACHE PATH
    "Directorio de compilación del kernel de destino")

function(agregar_modulo objetivo fuentes)
    set(salida "${CMAKE_CURRENT_BINARY_DIR}/kbuild/${objetivo}")
    add_custom_target(${objetivo} ALL
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${salida}"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different
                "${CMAKE_CURRENT_SOURCE_DIR}/${fuentes}/Kbuild"
                "${CMAKE_CURRENT_SOURCE_DIR}/${fuentes}/button_driver.c" "${salida}"
        COMMAND "${KERNEL_MAKE}" -C "${KDIR}" "M=${salida}" modules
        BYPRODUCTS "${salida}/button_driver.ko"
        VERBATIM
    )
    set_property(DIRECTORY APPEND PROPERTY ADDITIONAL_CLEAN_FILES "${salida}")
endfunction()
