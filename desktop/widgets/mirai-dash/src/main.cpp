/*
 * MIRAI — telemetry console (first Qt6 / QML application).
 *
 * A small native window that mirrors the status bar: it shows the same
 * readouts (kernel, boot environment, ZFS health, modules, network, input
 * method) and roots them in the shared status.sh. Rendering is pure Qt Quick,
 * which works under the software (pixman) backend used by the headless
 * session.
 */
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>

#include "telemetry.h"

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("mirai-dash"));
    app.setApplicationDisplayName(QStringLiteral("MIRAI — console de télémétrie"));
    app.setOrganizationName(QStringLiteral("MIRAI"));

    // The bridge is exposed to QML as a context property; the front-end binds
    // to Telemetry.readouts and calls Telemetry.toggleIme() / cycleIme().
    Telemetry telemetry;

    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Telemetry"), &telemetry);
    engine.loadFromModule("MiraiDash", "Main");
    if (engine.rootObjects().isEmpty())
        return 1;

    return app.exec();
}
