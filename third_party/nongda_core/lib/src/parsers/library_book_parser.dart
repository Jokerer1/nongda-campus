import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import '../models/library_book_models.dart';

/// Pure-Dart parser for HUNAU OPAC (`superlib.hunau.edu.cn`) HTML pages.
class LibraryBookParser {
  LibraryBookParser._();

  /// Parses total result count from search results HTML document.
  static int parseTotalCount(Document doc) {
    final numElement = doc.querySelector('.num h1') ?? doc.querySelector('.num');
    if (numElement != null) {
      final match = RegExp(r'共\s*(\d+)\s*条').firstMatch(numElement.text);
      if (match != null) {
        return int.tryParse(match.group(1) ?? '') ?? 0;
      }
    }

    final allText = doc.body?.text ?? '';
    final match = RegExp(r'共\s*(\d+)\s*条搜索结果').firstMatch(allText);
    if (match != null) {
      return int.tryParse(match.group(1) ?? '') ?? 0;
    }

    return 0;
  }

  /// Parses total page count from `#pagenum` or [totalCount] (20 items/page).
  static int parseTotalPages(Document doc, int totalCount) {
    final options = doc.querySelectorAll('#pagenum option');
    for (final opt in options) {
      final match = RegExp(r'\d+\s*/\s*(\d+)').firstMatch(opt.text.trim());
      if (match != null) {
        final pages = int.tryParse(match.group(1) ?? '');
        if (pages != null && pages > 0) return pages;
      }
    }
    if (totalCount > 0) {
      return (totalCount / 20).ceil();
    }
    return 0;
  }

  static bool _isIsbn(String s) {
    final cleaned = s.replaceAll(RegExp(r'[\s\-]'), '');
    return cleaned.length >= 8 &&
        RegExp(r'^\d+([0-9Xx])?$').hasMatch(cleaned);
  }

  static bool _isCallNumber(String s) {
    if (_isIsbn(s)) return false;
    if (s.contains('/')) return true;
    if (RegExp(r'^[A-Za-z0-9]+[\.\-\=][A-Za-z0-9]').hasMatch(s)) return true;
    return false;
  }

  static bool _isPublisher(String s) {
    if (s.contains('出版社') ||
        s.contains('书局') ||
        s.contains('书店') ||
        s.contains('公司') ||
        s.contains('编辑部') ||
        s.contains('音像') ||
        s.contains('出版')) {
      return true;
    }
    if ((s.contains(':') || s.contains('：')) && !s.startsWith('http')) {
      return true;
    }
    return false;
  }

  static bool _isDocType(String s) {
    return const {'M', 'B', 'C', 'J', 'D', 'R', 'S', 'P'}
        .contains(s.trim().toUpperCase());
  }

  static bool _isLanguage(String s) {
    return const {
      'chi',
      'eng',
      'chi eng',
      'eng chi',
      'fre',
      'ger',
      'jpn',
      'rus',
      'und',
    }.contains(s.trim().toLowerCase());
  }

  static bool _isYear(String s) {
    if (_isIsbn(s)) return false;
    return RegExp(r'(19\d\d|20\d\d)(\.\d+)?').hasMatch(s);
  }

  /// Parses book search result list from HTML string.
  static List<LibraryBook> parseBooksFromHtml(String html) =>
      parseBooksFromDocument(html_parser.parse(html));

  /// Parses book search result list from a parsed [Document].
  static List<LibraryBook> parseBooksFromDocument(Document doc) {
    final list = <LibraryBook>[];
    final items = doc.querySelectorAll('.list ul li');

    for (final li in items) {
      final detailParam =
          li.querySelector('input[name="detailParam"]')?.attributes['value'] ??
              '';
      if (detailParam.isEmpty) continue;

      final mainKey =
          li.querySelector('input[name="mainKey"]')?.attributes['value'] ?? '';
      var title =
          li.querySelector('input[name="title"]')?.attributes['value'] ?? '';
      final titleSpan =
          li.querySelector('.title span') ?? li.querySelector('.title');
      if (titleSpan != null && titleSpan.text.trim().isNotEmpty) {
        title = titleSpan.text.trim();
      }

      final pMap = <String, String>{};
      final pValues = <String>[];
      for (final p in li.querySelectorAll('.detail p')) {
        final text = p.text.trim();
        if (text.contains('：')) {
          final parts = text.split('：');
          final k = parts[0].trim();
          final v = parts.sublist(1).join('：').trim();
          pMap[k] = v;
          if (k != '信息' && v.isNotEmpty) {
            pValues.add(v);
          }
        } else if (text.contains(':')) {
          final parts = text.split(':');
          final k = parts[0].trim();
          final v = parts.sublist(1).join(':').trim();
          pMap[k] = v;
          if (k != '信息' && v.isNotEmpty) {
            pValues.add(v);
          }
        }
      }

      var author = '';
      var callNumber = '';
      var publisher = '';
      var isbn = '';
      var publishYear = '';
      var rawInfo = '';

      if (pMap.containsKey('信息')) {
        rawInfo = pMap['信息']!;
        final tokens = rawInfo.split(RegExp(r'\s+'));
        for (final token in tokens) {
          if (_isPublisher(token) && publisher.isEmpty) {
            publisher = token;
          } else if (_isYear(token) && publishYear.isEmpty) {
            publishYear = token;
          } else if (_isCallNumber(token) && callNumber.isEmpty) {
            callNumber = token;
          } else if (_isIsbn(token) && isbn.isEmpty) {
            isbn = token;
          }
        }
        if (tokens.length >= 3) {
          author = tokens[2];
        }

        if (callNumber.isEmpty && _isCallNumber(pMap['ISBN'] ?? '')) {
          callNumber = pMap['ISBN']!;
        }
        if (isbn.isEmpty && _isIsbn(pMap['出版时间'] ?? '')) {
          isbn = pMap['出版时间']!;
        }
      } else {
        final inputPublisher =
            li.querySelector('input[name="publisher"]')?.attributes['value'] ??
                '';
        final inputAuthor =
            li.querySelector('input[name="author"]')?.attributes['value'] ?? '';

        if (pMap.containsKey('作者') &&
            !_isCallNumber(pMap['作者']!) &&
            !_isIsbn(pMap['作者']!) &&
            !_isPublisher(pMap['作者']!)) {
          author = pMap['作者']!;
        } else if (inputAuthor.isNotEmpty &&
            !_isCallNumber(inputAuthor) &&
            !_isIsbn(inputAuthor) &&
            !_isPublisher(inputAuthor)) {
          author = inputAuthor;
        }

        final candidates = [
          ...pValues,
          if (inputPublisher.isNotEmpty) inputPublisher,
        ];

        for (final cand in candidates) {
          if (cand.isEmpty || _isDocType(cand) || _isLanguage(cand)) {
            continue;
          }
          if (callNumber.isEmpty && _isCallNumber(cand)) {
            callNumber = cand;
          } else if (publisher.isEmpty && _isPublisher(cand)) {
            publisher = cand;
          } else if (isbn.isEmpty && _isIsbn(cand)) {
            isbn = cand;
          } else if (publishYear.isEmpty && _isYear(cand)) {
            publishYear = cand;
          }
        }
      }

      list.add(LibraryBook(
        detailParam: detailParam,
        mainKey: mainKey,
        title: title,
        author: author,
        callNumber: callNumber,
        isbn: isbn,
        publisher: publisher,
        publishYear: publishYear,
        rawInfo: rawInfo,
      ));
    }

    return list;
  }

  /// Parses book detail and holdings from HTML string.
  static LibraryBookDetail parseBookDetailFromHtml(
    String html, {
    LibraryBook? defaultBook,
  }) =>
      parseBookDetailFromDocument(
        html_parser.parse(html),
        defaultBook: defaultBook,
      );

  /// Parses book detail and holdings from a parsed [Document].
  static LibraryBookDetail parseBookDetailFromDocument(
    Document doc, {
    LibraryBook? defaultBook,
  }) {
    var title = doc.querySelector('header .tit h1')?.text.trim() ??
        doc.querySelector('title')?.text.trim() ??
        defaultBook?.title ??
        '';

    if (title.contains(' / ')) {
      title = title.split(' / ').first.trim();
    }

    var author = defaultBook?.author ?? '';
    var callNumber = defaultBook?.callNumber ?? '';
    var subject = '';
    var isbn = defaultBook?.isbn ?? '';
    var price = '';
    var publishInfo = defaultBook?.publisher ?? '';
    var physicalDesc = '';
    var series = '';
    var summary = '';
    final additionalInfo = <String>[];
    final catalogItems = <MapEntry<String, String>>[];

    for (final p in doc.querySelectorAll('.catalog p')) {
      final text = p.text.trim();
      if (text.isEmpty) continue;
      final colonIndex = text.indexOf(RegExp(r'[:：]'));
      final key = colonIndex != -1 ? text.substring(0, colonIndex).trim() : '';
      final val =
          colonIndex != -1 ? text.substring(colonIndex + 1).trim() : text;

      if (key.isNotEmpty && val.isNotEmpty) {
        catalogItems.add(MapEntry(key, val));
      }

      if (key.contains('题名/责任者') || key == '题名') {
        if (val.contains(' / ')) {
          final parts = val.split(' / ');
          if (title.isEmpty) title = parts[0].trim();
          author = parts[1].trim();
        } else if (val.contains('/')) {
          final parts = val.split('/');
          if (title.isEmpty) title = parts[0].trim();
          author = parts[1].trim();
        } else if (author.isEmpty) {
          author = val;
        }
      } else if (key.contains('主题词/索书号') || key.contains('索书号')) {
        if (val.contains(' / ')) {
          final parts = val.split(' / ');
          subject = parts[0].trim();
          callNumber = parts[1].trim();
        } else if (val.startsWith('/')) {
          callNumber = val.replaceFirst(RegExp(r'^\s*/\s*'), '').trim();
        } else {
          callNumber = val;
        }
      } else if (key.contains('ISBN号/定价') || key.contains('ISBN')) {
        if (val.contains(' / ')) {
          final parts = val.split(' / ');
          isbn = parts[0].trim();
          price = parts[1].trim();
        } else {
          isbn = val;
        }
        if (isbn == '7-' || isbn == '/' || isbn == '-') {
          isbn = '';
        }
        if (price == '0元' || price == '0.00元' || price == '/') {
          price = '';
        }
      } else if (key.contains('出版项')) {
        publishInfo = val;
      } else if (key.contains('载体形态') || key.contains('形态')) {
        physicalDesc = val;
      } else if (key.contains('丛编项') || key.contains('丛书')) {
        series = val;
      } else if (key.contains('文摘题要') ||
          key.contains('简介') ||
          key.contains('摘要')) {
        summary = val;
      } else if (text.isNotEmpty) {
        additionalInfo.add(text);
      }
    }

    final holdings = <LibraryBookHolding>[];
    for (final table in doc.querySelectorAll('.tableLib .tableCon table')) {
      var barcode = '';
      var volume = '';
      var accessionNo = '';
      var copyType = '';
      var status = '';
      var holdingPrice = '';
      var holdingUnit = '';
      var location = '';
      var notes = '';

      for (final tr in table.querySelectorAll('tr')) {
        final th = tr.querySelector('th')?.text.trim() ?? '';
        final td = tr.querySelector('td')?.text.trim() ?? '';

        if (th == '条码号') {
          barcode = td;
        } else if (th == '卷册号') {
          volume = td;
        } else if (th == '登录号') {
          accessionNo = td;
        } else if (th == '单册类型') {
          copyType = td;
        } else if (th == '状态') {
          status = td;
        } else if (th == '单价') {
          holdingPrice = td;
        } else if (th == '馆藏单位') {
          holdingUnit = td;
        } else if (th == '典藏地') {
          location = td;
        } else if (th == '拒借' || th == '备注') {
          notes = td;
        }
      }

      if (barcode == '馆藏单位' || copyType == '到书时间' || location == '预约时间') {
        continue;
      }

      if (barcode.isNotEmpty || location.isNotEmpty || status.isNotEmpty) {
        holdings.add(LibraryBookHolding(
          barcode: barcode,
          volume: volume,
          accessionNo: accessionNo,
          copyType: copyType,
          status: status,
          price: holdingPrice,
          holdingUnit: holdingUnit,
          location: location,
          notes: notes,
        ));
      }
    }

    return LibraryBookDetail(
      title: title,
      author: author,
      callNumber: callNumber,
      subject: subject,
      isbn: isbn,
      price: price,
      publishInfo: publishInfo,
      physicalDesc: physicalDesc,
      series: series,
      summary: summary,
      additionalInfo: additionalInfo,
      holdings: holdings,
      catalogItems: catalogItems,
    );
  }

  /// Parses OPAC `lendStatus.action` HTML into [LibraryBorrowStatus].
  static LibraryBorrowStatus parseBorrowStatusFromHtml(String html) {
    final doc = html_parser.parse(html);
    return parseBorrowStatusFromDocument(doc);
  }

  /// Parses an OPAC `lendStatus.action` [Document] into [LibraryBorrowStatus].
  static LibraryBorrowStatus parseBorrowStatusFromDocument(Document doc) {
    final statusTitle = doc.querySelector('.num h1')?.text.trim() ?? '';
    final sn = doc.querySelector('#sn')?.attributes['value']?.trim() ?? '';
    final token =
        doc.querySelector('input[name="token"]')?.attributes['value']?.trim() ??
            '';

    final records = <LibraryBorrowRecord>[];
    for (final item in doc.querySelectorAll('.tableLib')) {
      final title = item.querySelector('.titBox')?.text.trim() ?? '';
      final renewParam = item.querySelector('.renewParam')?.text.trim() ?? '';
      var dueDate = item.querySelector('.dueDate')?.text.trim() ?? '';
      var renewDate = item.querySelector('.renewDate')?.text.trim() ?? '';
      var renewCount = item.querySelector('.renewCount')?.text.trim() ?? '';
      final renewMsg = item.querySelector('.renewMsg')?.text.trim() ?? '';

      var author = '';
      var barcode = '';
      var callNumber = '';
      var location = '';
      var borrowDate = '';
      final details = <MapEntry<String, String>>[];

      for (final row in item.querySelectorAll('.tableCon table tr')) {
        final th = row
                .querySelector('th')
                ?.text
                .replaceAll(RegExp(r'[:：\s]+$'), '')
                .trim() ??
            '';
        final tdEl = row.querySelector('td');
        if (tdEl == null) continue;
        if (tdEl.classes.contains('renewParam')) continue;
        final td = tdEl.text.trim();
        if (th.isEmpty && td.isEmpty) continue;

        if (th.isNotEmpty && td.isNotEmpty) {
          details.add(MapEntry(th, td));
        }

        if (th.contains('作者') || th.contains('责任者')) {
          author = td;
        } else if (th.contains('条码')) {
          barcode = td;
        } else if (th.contains('索书号')) {
          callNumber = td;
        } else if (th.contains('馆藏') || th.contains('地点')) {
          location = td;
        } else if (th.contains('借阅日期') || th.contains('借出日期')) {
          borrowDate = td;
        } else if (th.contains('应还日期') || th.contains('到期日期')) {
          if (dueDate.isEmpty) dueDate = td;
        } else if (th.contains('续借日期')) {
          if (renewDate.isEmpty) renewDate = td;
        } else if (th.contains('续借次数')) {
          if (renewCount.isEmpty) renewCount = td;
        }
      }

      if (title.isNotEmpty || details.isNotEmpty) {
        records.add(LibraryBorrowRecord(
          title: title.isEmpty ? '未知图书' : title,
          author: author,
          barcode: barcode,
          callNumber: callNumber,
          location: location,
          borrowDate: borrowDate,
          dueDate: dueDate,
          renewDate: renewDate,
          renewCount: renewCount,
          renewParam: renewParam,
          renewMsg: renewMsg,
          details: details,
        ));
      }
    }

    final countMatch = RegExp(r'(\d+)').firstMatch(statusTitle);
    final totalCount = countMatch != null
        ? int.tryParse(countMatch.group(1)!) ?? records.length
        : records.length;

    return LibraryBorrowStatus(
      totalCount: totalCount,
      statusTitle: statusTitle,
      sn: sn,
      token: token,
      records: records,
    );
  }

  /// Parses JSON response from `/sms/opac/user/renewAjax.action`.
  static LibraryRenewResult parseRenewResultFromJson(dynamic raw) {
    final map = raw is Map
        ? raw
        : (raw is String && raw.trim().isNotEmpty
            ? jsonDecode(raw) as Map<String, dynamic>
            : <String, dynamic>{});

    final errorMsg = map['errorMsg']?.toString().trim() ?? '';
    if (errorMsg.isNotEmpty) {
      return LibraryRenewResult(success: false, message: errorMsg);
    }

    final renewResultStr = map['renewResult']?.toString().trim() ?? '';
    if (renewResultStr.isEmpty || renewResultStr == 'null') {
      return const LibraryRenewResult(
        success: false,
        message: '未知结果，请联系管理员。',
      );
    }

    final inner = jsonDecode(renewResultStr) as Map<String, dynamic>;
    final renewMsg = inner['renewMsg']?.toString().trim() ?? '';
    final dueDate = inner['dueDate']?.toString().trim();
    final renewDate = inner['renewDate']?.toString().trim();
    final renewTimes = inner['renewTimes']?.toString().trim();
    final renewState = inner['renewState']?.toString().trim() ?? '';

    final isSuccess =
        renewState == 'true' || (dueDate != null && dueDate.isNotEmpty);
    final message = renewMsg.isNotEmpty
        ? renewMsg
        : (isSuccess ? '续借成功！' : '续借结束，返回结果为空！');

    return LibraryRenewResult(
      success: isSuccess,
      message: message,
      dueDate: dueDate?.isNotEmpty == true ? dueDate : null,
      renewDate: renewDate?.isNotEmpty == true ? renewDate : null,
      renewTimes: renewTimes?.isNotEmpty == true ? renewTimes : null,
    );
  }
}
