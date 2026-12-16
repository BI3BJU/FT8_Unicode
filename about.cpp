#include "about.h"

#include <QCoreApplication>
#include <QString>

#include "revision_utils.hpp"

#include "ui_about.h"
#include "moc_about.cpp"

CAboutDlg::CAboutDlg(QWidget *parent) :
  QDialog(parent),
  ui(new Ui::CAboutDlg)
{
  ui->setupUi(this);

  ui->labelTxt->setWordWrap (true);
  ui->labelTxt->setAlignment (Qt::AlignLeft | Qt::AlignTop);
  ui->labelTxt->setMinimumWidth (760);
  resize (920, 620);

  ui->labelTxt->setText ("<html><h2>"
                         + QCoreApplication::applicationName () + " v"
                         + QCoreApplication::applicationVersion () + "</h2>\n\n"
                         "Derived from JTDX v2.2.0.159;<br>"
                         "Derived from WSJT-X v1.7 r6462/FT8 v1.8-v2.0/FT4 v2.1/WSPR v2.1.2;<br>"
                         "&copy; 2026-2026 BI3BJU;<br>"
                         "&copy; 2001-2022 Joe Taylor K1JT, G4WJS, K9AN, IV3NWV;<br>"
                         "&copy; 2016-2022 Igor Chernikov UA3DJY, Arvo J&auml;rve ES1JA;<br><br>"
                         "List of contributors, GPLv3 license link.<br>"
                         "<a href=\"https://www.gnu.org/licenses/gpl-3.0.txt\">"
                         "https://www.gnu.org/licenses/gpl-3.0.txt</a><br><br>"
                         "开源网址：<a href=\"https://github.com/BI3BJU\">https://github.com/BI3BJU</a>");
}

CAboutDlg::~CAboutDlg()
{
}
