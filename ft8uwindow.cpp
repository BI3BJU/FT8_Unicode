#include "ft8uwindow.h"

#include <QPlainTextEdit>
#include <QPushButton>
#include <QLabel>
#include <QProgressBar>
#include <QListWidget>
#include <QTimer>
#include <QVBoxLayout>
#include <QHBoxLayout>
#include <QCloseEvent>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QJsonObject>
#include <QFile>
#include <QDateTime>
#include <QScrollBar>
#include <QColor>
#include <QMenu>
#include <QClipboard>
#include <QGuiApplication>
#include <QCoreApplication>
#include <QSettings>
#include <QLocale>
#include <QStandardPaths>

static QString displayState(const QString &internal)
{
  if (internal == QString::fromUtf8("发射完成")) return QCoreApplication::translate("Ft8uWindow", "Transmit complete");
  if (internal == QString::fromUtf8("发射中止")) return QCoreApplication::translate("Ft8uWindow", "Transmit aborted");
  if (internal == QString::fromUtf8("接收完整")) return QCoreApplication::translate("Ft8uWindow", "Received complete");
  if (internal == QString::fromUtf8("接收错误")) return QCoreApplication::translate("Ft8uWindow", "Receive error");
  if (internal == QString::fromUtf8("接收欠缺")) return QCoreApplication::translate("Ft8uWindow", "Receive incomplete");
  if (internal == QString::fromUtf8("接收中"))   return QCoreApplication::translate("Ft8uWindow", "Receiving");
  if (internal == QString::fromUtf8("发射中"))   return QCoreApplication::translate("Ft8uWindow", "Transmitting");
  return internal;
}

Ft8uWindow::Ft8uWindow(const QString &dataDir, QWidget *parent, bool embedded)
  : QWidget(parent), m_dataDir(dataDir), m_embedded(embedded)
{
  if(!m_embedded) setWindowFlags(Qt::Window | Qt::WindowStaysOnTopHint |
                                 Qt::WindowMinimizeButtonHint | Qt::WindowCloseButtonHint);
  setWindowTitle("FT8 Unicode");
  if(m_embedded) { setStyleSheet("Ft8uWindow{border:1px solid #888;}"); setMinimumHeight(200); }
  else resize(640, 720);

  auto *root = new QVBoxLayout(this);

  txtInput = new QPlainTextEdit(this);
  txtInput->setPlaceholderText(QCoreApplication::translate("Ft8uWindow", "Text to send (max 143 UTF-8 / BMP bytes)"));
  txtInput->setFixedHeight(80);

  lblCount = new QLabel(this);

  auto *inputRow = new QHBoxLayout();
  btnSendStop = new QPushButton(QCoreApplication::translate("Ft8uWindow", "Transmit"), this);
  btnSendStop->setFixedSize(80, 80);   // square, same height as the input field
  inputRow->addWidget(txtInput, 1);
  inputRow->addWidget(btnSendStop, 0, Qt::AlignVCenter);

  lblHint = new QLabel(this);
  lblHint->setStyleSheet("color:#c0392b;");
  root->addWidget(lblHint);

  history = new QListWidget(this);
  history->setSelectionMode(QAbstractItemView::SingleSelection);
  root->addWidget(history, 1);
  root->addLayout(inputRow);
  root->addWidget(lblCount);

  connect(txtInput, &QPlainTextEdit::textChanged, this, &Ft8uWindow::validate);
  connect(btnSendStop, &QPushButton::clicked, this, &Ft8uWindow::onSendStop);
  history->setContextMenuPolicy(Qt::CustomContextMenu);
  connect(history, &QWidget::customContextMenuRequested, this, &Ft8uWindow::showHistoryMenu);

  updateSendButtonStyle();
  validate();
  loadHistory();
}

void Ft8uWindow::setTxProgress(int framesSent, int framesTotal, int bytesTotal)
{
  m_framesTotal = qMax(0, framesTotal);
  m_framesSent = qBound(0, framesSent, m_framesTotal);
  m_bytesTotal = qMax(0, bytesTotal);
  refreshCountLabel();
}

void Ft8uWindow::refreshCountLabel()
{
  int bytesSent = 0;
  if (m_framesTotal > 0) {
    bytesSent = (m_framesSent >= m_framesTotal) ? m_bytesTotal
               : qMin(m_bytesTotal, 9 * m_framesSent);
  }
  const int timeSent = m_framesSent * 15;
  const int timeTotal = m_framesTotal * 15;
  lblCount->setText(QCoreApplication::translate("Ft8uWindow", "Bytes %1/%2   Frames %3/%4   Time %5/%6 s")
                      .arg(bytesSent).arg(m_bytesTotal)
                      .arg(m_framesSent).arg(m_framesTotal)
                      .arg(timeSent).arg(timeTotal));
}
void Ft8uWindow::showHistoryMenu(const QPoint &pos)
{
  QMenu menu(this);
  QAction *aCopy = menu.addAction(QCoreApplication::translate("Ft8uWindow", "Copy"));
  QAction *aCopyAll = menu.addAction(QCoreApplication::translate("Ft8uWindow", "Copy all"));
  menu.addSeparator();
  QAction *aClear = menu.addAction(QCoreApplication::translate("Ft8uWindow", "Clear history"));

  connect(aCopy, &QAction::triggered, this, [this] {
    QStringList lines;
    const auto sel = history->selectedItems();
    if (!sel.isEmpty()) { for (auto *it : sel) lines << it->text(); }
    else if (history->currentItem()) lines << history->currentItem()->text();
    if (!lines.isEmpty()) QGuiApplication::clipboard()->setText(lines.join("\n"));
  });
  connect(aCopyAll, &QAction::triggered, this, [this] {
    QStringList lines;
    for (int i = 0; i < history->count(); ++i) lines << history->item(i)->text();
    QGuiApplication::clipboard()->setText(lines.join("\n"));
  });
  connect(aClear, &QAction::triggered, this, [this] {
    history->clear();
    QFile::remove(m_dataDir + "/FT8_Unicode.txt");
  });

  menu.exec(history->viewport()->mapToGlobal(pos));
}
void Ft8uWindow::showFront()
{
  if(m_embedded) { show(); return; }
  showNormal();
  raise();
  activateWindow();
}

void Ft8uWindow::forceClose()
{
  m_allowClose = true;
  close();
}

void Ft8uWindow::closeEvent(QCloseEvent *e)
{
  if(m_embedded || m_allowClose) { e->accept(); return; }
  e->ignore();
  setError(QCoreApplication::translate("Ft8uWindow", "FT8 Unicode window cannot be closed (minimize it instead)"));
}

void Ft8uWindow::cancelSend()
{
  m_sending = false;
  txtInput->setReadOnly(false);
  btnSendStop->setText(QCoreApplication::translate("Ft8uWindow", "Transmit"));
  updateSendButtonStyle();
  setTxProgress(0, 0, 0);
  validate();
}

void Ft8uWindow::updateSendButtonStyle()
{
  const QString bg = m_sending ? QStringLiteral("#27ae60") : QStringLiteral("#c0392b");
  btnSendStop->setStyleSheet(QString("QPushButton{background:%1;color:white;border:1px solid #7f8c8d;border-radius:4px;}QPushButton:disabled{background:#d9b4b0;color:#f2f2f2;}").arg(bg));
}

void Ft8uWindow::onSend()
{
  if (m_sending) return;
  const QByteArray b = txtInput->toPlainText().toUtf8();
  m_sending = true;
  txtInput->setReadOnly(true);
  btnSendStop->setText(QCoreApplication::translate("Ft8uWindow", "Stop"));
  updateSendButtonStyle();
  emit sendRequested(b);
}

void Ft8uWindow::onSendStop()
{
  if (m_sending) onStop();
  else if (btnSendStop->isEnabled()) onSend();
}

void Ft8uWindow::onStop()
{
  emit stopRequested();   // MainWindow decides: finishSend() when frames were sent, cancelSend() otherwise
}

void Ft8uWindow::finishSend()
{
  m_sending = false;
  txtInput->setReadOnly(false);
  txtInput->clear();   // triggers validate() and resets the counters
  btnSendStop->setText(QCoreApplication::translate("Ft8uWindow", "Transmit"));
  updateSendButtonStyle();
  setTxProgress(0, 0, 0);
  btnSendStop->setEnabled(false);
}

void Ft8uWindow::setProgress(int k, int n)
{
  if (k >= n) finishSend();
}

void Ft8uWindow::setError(const QString &msg)
{
  lblHint->setText(msg);
}

void Ft8uWindow::validate()
{
  if (m_sending) return;
  const QByteArray b = txtInput->toPlainText().toUtf8();
  QString err;
  int n = b.size();
  if (n == 0) err = QString();
  else if (n > 143) err = QCoreApplication::translate("Ft8uWindow", "Over 143 bytes (currently %1)").arg(n);
  else {
    for (int i = 0; i < n; ++i) {
      unsigned char c = (unsigned char)b.at(i);
      if (c == 0) { err = QCoreApplication::translate("Ft8uWindow", "Contains illegal character U+0000"); break; }
      if (c >= 0xF0) { err = QCoreApplication::translate("Ft8uWindow", "Only BMP characters are supported"); break; }
      if (c == 0xED && i + 1 < n && ((unsigned char)b.at(i+1) & 0xE0) == 0xA0) {
        err = QCoreApplication::translate("Ft8uWindow", "Contains surrogate characters"); break;
      }
    }
  }
  if (err.isEmpty() && n > 0) {
    int frames = (n + 9) / 9;
    setTxProgress(0, frames, n);
    lblHint->clear();
    btnSendStop->setEnabled(true);
  } else {
    setTxProgress(0, 0, 0);
    lblHint->setText(err);
    btnSendStop->setEnabled(false);
  }
  refreshCountLabel();
}

static QString historyLine(const QString &dir, const QString &state, int frames, int freq, const QString &text, const QDateTime &when = QDateTime())
{
  QString tag = QCoreApplication::translate("Ft8uWindow", "TX");
  if (dir == "RX") tag = QCoreApplication::translate("Ft8uWindow", "RX");
  QString head = QString("%1  %2  %3  %4 Hz")
                   .arg((when.isValid() ? when : QDateTime::currentDateTimeUtc()).toString("hh:mm:ss"), tag, displayState(state))
                   .arg(freq);
  Q_UNUSED(frames);
  return head + "\n" + text;
}

void Ft8uWindow::appendHistory(const QString &dir, const QString &state, int frames, int freq, const QString &text, const QDateTime &when)
{
  const QDateTime ts = when.isValid() ? when : QDateTime::currentDateTimeUtc();
  auto *item = new QListWidgetItem(historyLine(dir, state, frames, freq, text, ts), history);
  item->setTextAlignment(dir == "TX" ? Qt::AlignRight : Qt::AlignLeft);
  item->setForeground(dir == "TX" ? QColor("#1f4e79") : QColor("#333333"));
  history->scrollToBottom();

  writeHistoryFile(dir, state, frames, freq, text, ts);
}

static QString directionCode(const QString &dir)
{
  return dir == "TX" ? QString("transmit") : QString("receive");
}

static QString stateCode(const QString &state)
{
  if (state == QString::fromUtf8("发射完成")) return "transmit_complete";
  if (state == QString::fromUtf8("发射中止")) return "transmit_abort";
  if (state == QString::fromUtf8("接收完整")) return "received_complete";
  if (state == QString::fromUtf8("接收错误")) return "received_error";
  if (state == QString::fromUtf8("接收欠缺")) return "received_incomplete";
  return state;
}

static QString stateLabel(const QString &code)
{
  if (code == "transmit_complete") return QCoreApplication::translate("Ft8uWindow", "Transmit complete");
  if (code == "transmit_abort") return QCoreApplication::translate("Ft8uWindow", "Transmit aborted");
  if (code == "received_complete") return QCoreApplication::translate("Ft8uWindow", "Received complete");
  if (code == "received_error") return QCoreApplication::translate("Ft8uWindow", "Receive error");
  if (code == "received_incomplete") return QCoreApplication::translate("Ft8uWindow", "Receive incomplete");
  return code;
}

static QString currentAppLang()
{
  QString l = QCoreApplication::instance()
                ? QCoreApplication::instance()->property("appLanguage").toString()
                : QString();
  if (l.isEmpty()) l = QLocale::system().name();
  return l.replace('_', '-');
}

void Ft8uWindow::writeHistoryFile(const QString &dir, const QString &state, int frames, int freq, const QString &text, const QDateTime &when, const QString &band)
{
  Q_UNUSED(dir); Q_UNUSED(frames);
  const QDateTime ts = when.isValid() ? when : QDateTime::currentDateTimeUtc();
  QString body = text;
  body.replace('\r', ' ').replace('\n', ' ');
  QString line = QString("%1  %2  %3Hz  %4")
                   .arg(ts.toString("yyyy-MM-dd HH:mm:ss"), band.isEmpty() ? QString("-") : band)
                   .arg(freq)
                   .arg(stateCode(state));
  if (!body.isEmpty()) line += " " + body;
  QFile f(m_dataDir + "/FT8_Unicode.txt");
  if (f.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text)) {
    f.write(line.toUtf8());
    f.write("\n");
    f.close();
  }
}

// Streaming receive: state 0 updates the in-progress RX item in place; the final
// state folds that item into a completed entry and writes it to the history file.
static QString rxHead(const QDateTime &when, const QString &band, int freq, const QString &state)
{
  return QString("%1 %2 %3 %4Hz %5")
      .arg(when.toString("yyyy-MM-dd"))
      .arg(when.toString("hh:mm:ss"))
      .arg(band.isEmpty() ? QString("-") : band)
      .arg(freq)
      .arg(displayState(state));
}

void Ft8uWindow::streamRx(int state, int freq, int frames, const QString &band, const QDateTime &when, const QString &text)
{
  const QString st = state == 1 ? QString::fromUtf8("接收完整")
                   : state == 2 ? QString::fromUtf8("接收错误")
                   : state == 0 ? QString::fromUtf8("接收中")
                                : QString::fromUtf8("接收欠缺");
  auto it = m_rxAssembling.find(freq);
  if (state == 0) {
    if (it == m_rxAssembling.end()) {
      m_rxWhen[freq] = when;
      m_rxBand[freq] = band;
      auto *item = new QListWidgetItem(rxHead(m_rxWhen[freq], band, freq, st) + "\n" + text, history);
      item->setTextAlignment(Qt::AlignLeft);
      item->setForeground(QColor("#333333"));
      m_rxAssembling.insert(freq, item);
    } else {
      it.value()->setText(rxHead(m_rxWhen.value(freq), m_rxBand.value(freq), freq, st) + "\n" + text);
    }
    history->scrollToBottom();
    return;
  }
  if (it != m_rxAssembling.end()) {
    const QDateTime whenAt = m_rxWhen.value(freq, when);
    const QString b = m_rxBand.value(freq);
    it.value()->setText(rxHead(whenAt, b, freq, st) + "\n" + text);
    m_rxAssembling.erase(it);
    m_rxWhen.remove(freq);
    m_rxBand.remove(freq);
    writeHistoryFile("RX", st, frames, freq, text, when, b);
    history->scrollToBottom();
    return;
  }
  writeHistoryFile("RX", st, frames, freq, text, when, band);
  auto *item = new QListWidgetItem(rxHead(when, band, freq, st) + "\n" + text, history);
  item->setTextAlignment(Qt::AlignLeft);
  item->setForeground(QColor("#333333"));
  history->scrollToBottom();
}


static QString txHead(const QDateTime &when, const QString &band, int freq, const QString &state)
{
  return QString("%1 %2 %3 %4Hz %5")
      .arg(when.toString("yyyy-MM-dd"))
      .arg(when.toString("hh:mm:ss"))
      .arg(band.isEmpty() ? QString("-") : band)
      .arg(freq)
      .arg(displayState(state));
}

static QString utf8Display(const QByteArray &raw)
{
  QByteArray in = raw;
  while (!in.isEmpty() && in.endsWith('\0')) in.chop(1);
  QString out;
  int i = 0;
  while (i < in.size()) {
    const unsigned char c = static_cast<unsigned char>(in.at(i));
    int len = 0;
    if (c < 0x80) len = 1;
    else if ((c & 0xE0) == 0xC0) len = 2;
    else if ((c & 0xF0) == 0xE0) len = 3;
    else if ((c & 0xF8) == 0xF0) len = 4;
    bool ok = len > 0 && i + len <= in.size();
    if (ok && len > 1) {
      for (int j = 1; j < len; ++j) {
        if ((static_cast<unsigned char>(in.at(i + j)) & 0xC0) != 0x80) { ok = false; break; }
      }
    }
    if (!ok) {
      out += QChar(0xFFFD);
      ++i;
    } else {
      out += QString::fromUtf8(in.constData() + i, len);
      i += len;
    }
  }
  return out;
}
void Ft8uWindow::startTx(int frames, int freq, const QString &band, const QString &text)
{
  m_txItemFrames = frames;
  m_txItemText = text;
  m_txItemFreq = freq;
  m_txItemBand = band;
  m_txItemWhen = QDateTime::currentDateTimeUtc();
  m_txBody.clear();
  m_txItem = new QListWidgetItem(txHead(m_txItemWhen, band, freq, QString::fromUtf8("发射中")) + "\n", history);
  m_txItem->setTextAlignment(Qt::AlignRight);
  m_txItem->setForeground(QColor("#1f4e79"));
  history->scrollToBottom();
}

void Ft8uWindow::streamTx(int idx, int frames, int freq, const QString &band, const QByteArray &frameBytes)
{
  Q_UNUSED(idx);
  if (!m_txItem) startTx(frames, freq, band, QString());
  if (!m_txItem) return;
  m_txBody.append(frameBytes);
  m_txItem->setText(txHead(m_txItemWhen, m_txItemBand, m_txItemFreq, QString::fromUtf8("发射中"))
                    + "\n" + utf8Display(m_txBody));
  history->scrollToBottom();
}

void Ft8uWindow::finishTx(const QString &state)
{
  if (!m_txItem) return;
  const QString body = utf8Display(m_txBody);
  m_txItem->setText(txHead(m_txItemWhen, m_txItemBand, m_txItemFreq, state) + "\n" + body);
  writeHistoryFile("TX", state, m_txItemFrames, m_txItemFreq, body, m_txItemWhen, m_txItemBand);
  m_txItem = nullptr;
  history->scrollToBottom();
}
void Ft8uWindow::loadHistory()
{
  QFile f(m_dataDir + "/FT8_Unicode.txt");
  if (!f.open(QIODevice::ReadOnly | QIODevice::Text)) return;
  QStringList lines;
  while (!f.atEnd()) {
    lines << QString::fromUtf8(f.readLine()).trimmed();
    if (lines.size() > 200) lines.removeFirst();
  }
  f.close();
  static const QRegularExpression re(
      QStringLiteral("^(\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2})  (\\d+(?:\\.\\d+)?MHz)  (\\d+)Hz  (transmit_complete|transmit_abort|received_complete|received_error|received_incomplete)(?: (.*))?$"));
  for (const QString &ln : lines) {
    const QRegularExpressionMatch m = re.match(ln);
    if (!m.hasMatch()) continue;
    const QString code = m.captured(4);
    const QString dir = code.startsWith("received_") ? QString("RX") : QString("TX");
    const QString state = stateLabel(code);
    const int freq = m.captured(3).toInt();
    const QString text = m.captured(5);
    const QDateTime ts = QDateTime::fromString(m.captured(1), "yyyy-MM-dd HH:mm:ss");
    const QString band = m.captured(2);
    const QString head = (dir == "TX") ? txHead(ts, band, freq, state) : rxHead(ts, band, freq, state);
    auto *item = new QListWidgetItem(head + "\n" + text, history);
    item->setTextAlignment(dir == "TX" ? Qt::AlignRight : Qt::AlignLeft);
    item->setForeground(dir == "TX" ? QColor("#1f4e79") : QColor("#333333"));
  }
  history->scrollToBottom();
}
