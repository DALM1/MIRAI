/*
 * MIRAI — telemetry bridge (C++ -> QML).
 *
 * Exposes the system readouts to the QML front-end. Instead of duplicating the
 * probes, it runs the same status.sh used by the status bar and parses the
 * one-line JSON it returns: a single source of truth for both surfaces. The
 * input-method helpers drive fcitx5 exactly like the waybar IME module does.
 */
#pragma once

#include <QHash>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

class Telemetry : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList readouts READ readouts NOTIFY readoutsChanged)

public:
    explicit Telemetry(QObject *parent = nullptr);

    QVariantList readouts() const { return m_readouts; }

    // Input-method actions, mirroring the waybar IME module.
    Q_INVOKABLE void toggleIme();
    Q_INVOKABLE void cycleIme();

signals:
    void readoutsChanged();

private:
    void refresh(const QString &id);   // probe one readout, then rebuild
    void rebuild();                    // emit the assembled list to QML
    QVariantMap probe(const QString &mode) const;

    QString m_script;                  // path to the shared status.sh
    QStringList m_order;               // readout ids, in display order
    QHash<QString, QString> m_labels;  // id -> display label
    QVariantMap m_values;              // id -> {value, tooltip, state}
    QVariantList m_readouts;
};
