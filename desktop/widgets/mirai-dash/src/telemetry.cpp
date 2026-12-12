/*
 * MIRAI — telemetry bridge implementation.
 *
 * Every probe shells out to the same status.sh the waybar modules use, then
 * reads back its one-line JSON ({text, tooltip, class}). That keeps a single
 * source of truth: the console shows exactly what the bar shows, without a
 * second copy of the FreeBSD probes.
 */
#include "telemetry.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QTimer>

namespace {

// Where the shared status script lives inside the VM. Overridable via the
// MIRAI_STATUS environment variable so the binary can also run from a checkout
// while developing.
QString statusScript()
{
    const QByteArray fromEnv = qgetenv("MIRAI_STATUS");
    if (!fromEnv.isEmpty())
        return QString::fromLocal8Bit(fromEnv);
    return QStringLiteral("/usr/local/etc/mirai/theme/status.sh");
}

// Runs "sh <script> <mode>" and maps the returned JSON onto the small record
// the QML side binds to: value (short label), tooltip, state (style class).
QVariantMap runScript(const QString &script, const QString &mode)
{
    QVariantMap rec;
    rec.insert("value", QStringLiteral("--"));
    rec.insert("tooltip", QString());
    rec.insert("state", QStringLiteral("unknown"));

    QProcess proc;
    proc.start(QStringLiteral("/bin/sh"), {script, mode});
    if (!proc.waitForStarted(2000)) {
        rec.insert("tooltip", QStringLiteral("sonde injoignable"));
        return rec;
    }
    if (!proc.waitForFinished(3000)) {
        proc.kill();
        proc.waitForFinished(500);
        rec.insert("tooltip", QStringLiteral("délai de sonde dépassé"));
        return rec;
    }

    const QJsonDocument doc =
        QJsonDocument::fromJson(proc.readAllStandardOutput().trimmed());
    if (!doc.isObject())
        return rec;

    const QJsonObject obj = doc.object();
    rec.insert("value", obj.value(QStringLiteral("text")).toString());
    rec.insert("tooltip", obj.value(QStringLiteral("tooltip")).toString());
    rec.insert("state", obj.value(QStringLiteral("class")).toString());
    return rec;
}

} // namespace

Telemetry::Telemetry(QObject *parent)
    : QObject(parent)
    , m_script(statusScript())
{
    // The readouts shown by the console, in display order. "ime" is refreshed
    // faster than the rest because it tracks an interactive state.
    struct Spec {
        const char *id;
        const char *label;
        int intervalMs;
    };
    const Spec specs[] = {
        {"kernel", "NOYAU", 5000},
        {"be", "ENV. DÉMARRAGE", 30000},
        {"pool", "ZFS", 30000},
        {"mods", "MODULES", 60000},
        {"net", "RÉSEAU", 5000},
        {"ime", "SAISIE", 2000},
    };

    for (const Spec &spec : specs) {
        const QString id = QString::fromLatin1(spec.id);
        m_order.append(id);
        m_labels.insert(id, QString::fromUtf8(spec.label));

        m_values.insert(id, runScript(m_script, id));

        QTimer *timer = new QTimer(this);
        timer->setInterval(spec.intervalMs);
        connect(timer, &QTimer::timeout, this, [this, id] { refresh(id); });
        timer->start();
    }

    rebuild();
}

void Telemetry::refresh(const QString &id)
{
    m_values.insert(id, probe(id));
    rebuild();
}

void Telemetry::rebuild()
{
    QVariantList list;
    list.reserve(m_order.size());
    for (const QString &id : m_order) {
        QVariantMap entry = m_values.value(id).toMap();
        entry.insert("id", id);
        entry.insert("label", m_labels.value(id));
        list.append(entry);
    }
    m_readouts = list;
    emit readoutsChanged();
}

QVariantMap Telemetry::probe(const QString &mode) const
{
    return runScript(m_script, mode);
}

void Telemetry::toggleIme()
{
    // Same action as a left click on the waybar IME module.
    QProcess::startDetached(QStringLiteral("fcitx5-remote"), {QStringLiteral("-t")});
    // fcitx5 applies the switch asynchronously: re-probe a moment later so the
    // console reflects the new state instead of the previous one.
    QTimer::singleShot(250, this, [this] { refresh(QStringLiteral("ime")); });
}

void Telemetry::cycleIme()
{
    // Same action as a right click on the waybar IME module.
    QProcess::startDetached(QStringLiteral("/bin/sh"),
                            {m_script, QStringLiteral("ime-next")});
    QTimer::singleShot(250, this, [this] { refresh(QStringLiteral("ime")); });
}
