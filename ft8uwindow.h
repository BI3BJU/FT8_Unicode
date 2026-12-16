#ifndef FT8UWINDOW_H
#define FT8UWINDOW_H

#include <QWidget>
#include <QDateTime>
#include <QString>
#include <QHash>

class QPlainTextEdit;
class QPushButton;
class QLabel;
class QProgressBar;
class QListWidget;
class QListWidgetItem;
class QTimer;
class QCloseEvent;

// FT8 Unicode front window: input, send/stop, history (TX right / RX left).
// Close is blocked; minimize is allowed.
class Ft8uWindow : public QWidget
{
  Q_OBJECT
public:
  explicit Ft8uWindow(const QString &dataDir, QWidget *parent = nullptr, bool embedded = false);
  void showFront();
  void showHistoryMenu(const QPoint &pos);
  void setTxProgress(int framesSent, int framesTotal, int bytesTotal);
  void finishSend();
  void cancelSend();
  void updateSendButtonStyle();
  void refreshCountLabel();
  void forceClose();
  void loadHistory();

public slots:
  void setProgress(int k, int n);
  void setError(const QString &msg);
  void appendHistory(const QString &dir, const QString &state, int frames,
                     int freq, const QString &text, const QDateTime &when = QDateTime());
  void streamRx(int state, int freq, int frames, const QString &band, const QDateTime &when, const QString &text);
  void startTx(int frames, int freq, const QString &band, const QString &text);
  void streamTx(int idx, int frames, int freq, const QString &band, const QByteArray &frameBytes);
  void finishTx(const QString &state);

signals:
  void sendRequested(const QByteArray &utf8);
  void stopRequested();

protected:
  void closeEvent(QCloseEvent *e) override;

private slots:
  void onSend();
  void onStop();
  void onSendStop();
  void validate();

private:
  QPlainTextEdit *txtInput = nullptr;
  QLabel *lblCount = nullptr;
  int m_framesSent = 0;
  int m_framesTotal = 0;
  int m_bytesTotal = 0;
  QLabel *lblHint = nullptr;
  QPushButton *btnSendStop = nullptr;
  QListWidget *history = nullptr;
  QString m_dataDir;
  QHash<int, QListWidgetItem*> m_rxAssembling;
  QHash<int, QDateTime> m_rxWhen;
  QHash<int, QString> m_rxBand;
  QListWidgetItem *m_txItem = nullptr;
  int m_txItemFrames = 0;
  QString m_txItemText;
  int m_txItemFreq = 0;
  QDateTime m_txItemWhen;
  QString m_txItemBand;
  QByteArray m_txBody;
  void writeHistoryFile(const QString &dir, const QString &state, int frames, int freq, const QString &text, const QDateTime &when, const QString &band = QString());
  bool m_sending = false;
  bool m_allowClose = false;
  bool m_embedded = false;
};

#endif
