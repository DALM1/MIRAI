# MIRAI — telemetry console (first Qt6 / QML application).
#
# Built inside the VM by build.sh (the binary is aarch64/FreeBSD, so it links
# against the Qt6 packages installed there, not against anything on the host).
cmake_minimum_required(VERSION 3.21)

project(mirai-dash VERSION 0.1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Quick)

# Standard Qt setup (AUTOMOC/AUTOUIC, sane defaults for QML modules).
qt_standard_project_setup()

# Resource prefix for QML modules (silences the QTP0001 developer warning).
qt_policy(SET QTP0001 NEW)

qt_add_executable(mirai-dash
    src/main.cpp
    src/telemetry.cpp
    src/telemetry.h
)

# Compiles the QML front-end into a resource module named "MiraiDash", loaded
# at start-up with QQmlApplicationEngine::loadFromModule().
qt_add_qml_module(mirai-dash
    URI MiraiDash
    VERSION 1.0
    QML_FILES Main.qml
)

target_link_libraries(mirai-dash PRIVATE Qt6::Quick)

install(TARGETS mirai-dash RUNTIME DESTINATION bin)
