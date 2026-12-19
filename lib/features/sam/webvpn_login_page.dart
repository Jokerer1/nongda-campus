import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../app.dart';
import '../../core/credential_store.dart';
import '../../theme/app_theme.dart';

/// 流量下访问校内系统的通路：由 App 自己去网关页面上把账号填进去。
///
/// 为什么不是纯 HTTP：webvpn 的登录页把内网 CAS 一起代理了
/// （`/https/<webvpn 自身 hex>/cas/login?service=…`），那个页面的提交逻辑
/// 由页面自己的 JS 负责（签名、加密、二次跳转）。在 WebView 里填表 + 触发
/// 页面自己的提交，比在 Dart 里重放一套加密稳得多。
///
/// 凭据来自系统密钥库（登录时存下的学号密码），所以用户不需要输任何东西。
/// 自动失败（比如要求二次认证）才退化成手动：页面本身就能输入。
class WebvpnLoginPage extends StatefulWidget {
  const WebvpnLoginPage({super.key, this.auto = true});

  /// 是否尝试自动填表。用户手动进来的场景可以传 false。
  final bool auto;

  @override
  State<WebvpnLoginPage> createState() => _WebvpnLoginPageState();
}

class _WebvpnLoginPageState extends State<WebvpnLoginPage> {
  static const _entry = 'https://webvpn.hunau.edu.cn/login';

  late final WebViewController _c;
  var _here = '';
  var _done = false;
  var _submitted = false;
  var _autoTries = 0;
  var _status = '正在打开网关…';
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onUrlChange: (c) {
            final u = c.url;
            if (u != null) _check(u);
          },
          onPageFinished: _check,
        ),
      )
      ..loadRequest(Uri.parse(_entry));
    if (widget.auto) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _startAuto());
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _startAuto() async {
    if (!mounted) return;
    String user = '';
    String pass = '';
    try {
      final creds =
          await SecureCredentialStore(CampusScope.of(context).store)
              .readCredentials();
      user = creds?.username ?? '';
      pass = creds?.password ?? '';
    } catch (_) {}
    if (!mounted) return;
    if (user.isEmpty || pass.isEmpty) {
      setState(() => _status = '没有可用凭据，请在下面手动登录');
    } else {
      setState(() => _status = '正在自动填写账号…');
    }
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 1500), (t) async {
      if (!mounted || _done) {
        t.cancel();
        return;
      }
      _autoTries++;
      if (_autoTries > 40) {
        t.cancel();
        if (mounted) setState(() => _status = '自动登录没成功，请手动输入');
        return;
      }
      // 先看是不是已经进站了——会话还在时网关会直接放行，页面上没有密码框。
      try {
        final probe = await _c.runJavaScriptReturningResult(_probeJs);
        if (probe.toString().replaceAll('"', '') == 'out') {
          _succeed();
          return;
        }
      } catch (_) {}
      if (user.isEmpty || pass.isEmpty || _submitted) return;
      try {
        final r = await _c.runJavaScriptReturningResult(_fillJs(user, pass));
        final s = r.toString().replaceAll('"', '');
        if (s == 'click' || s == 'submit') {
          _submitted = true;
          if (mounted) setState(() => _status = '已提交，等待网关放行…');
        }
      } catch (_) {}
    });
  }

  void _succeed() {
    if (_done) return;
    _done = true;
    _poll?.cancel();
    if (mounted) Navigator.of(context).pop(true);
  }

  /// 还停在登录表单上吗：页面上（含 iframe）只要还有密码框就算没进去。
  static const _probeJs = '''
(function(){
  try{
    var docs=[document];
    var fs=document.querySelectorAll('iframe');
    for(var k=0;k<fs.length;k++){try{if(fs[k].contentDocument)docs.push(fs[k].contentDocument);}catch(e){}}
    for(var d=0;d<docs.length;d++){
      try{ if(docs[d].querySelector('input[type=password]')) return 'form'; }catch(e){}
    }
    return 'out';
  }catch(e){return 'err';}
})()
''';

  /// 填表并触发页面自己的提交。
  ///
  /// 真机截图确认这个 CAS 页是单页应用：两个输入框只有 placeholder，没有
  /// name，也没有 form 元素——所以不能靠 `document.querySelector('form')`。
  /// 直接扫所有 input，按 type 认用户名框和密码框；提交优先点按钮（SPA 的
  /// 提交逻辑挂在按钮 click 上，form.submit 反而无效）。
  String _fillJs(String user, String pass) {
    final u = jsonEncode(user);
    final p = jsonEncode(pass);
    return '''
(function(){
  try{
    if(window.__nv_done){return 'filled';}
    var docs=[document];
    var fs=document.querySelectorAll('iframe');
    for(var k=0;k<fs.length;k++){try{if(fs[k].contentDocument)docs.push(fs[k].contentDocument);}catch(e){}}
    var ui=null,pi=null,ck=null;
    for(var d=0;d<docs.length;d++){
      var all=docs[d].querySelectorAll('input');
      for(var i=0;i<all.length;i++){
        var el=all[i],t=(el.type||'text').toLowerCase();
        if(t==='password'){if(!pi)pi=el;}
        else if(t==='checkbox'){if(!ck)ck=el;}
        else if(t==='text'||t==='tel'||t==='email'){if(!ui)ui=el;}
      }
      if(ui&&pi)break;
    }
    if(!ui||!pi)return 'noinput';
    function set(el,v){
      var d=Object.getOwnPropertyDescriptor(el.constructor.prototype,'value');
      if(d&&d.set){d.set.call(el,v);}else{el.value=v;}
      el.dispatchEvent(new Event('input',{bubbles:true}));
      el.dispatchEvent(new Event('change',{bubbles:true}));
    }
    set(ui,$u);set(pi,$p);
    if(ck){ck.click();}
    var doc=ui.ownerDocument,hit=null;
    var bs=doc.querySelectorAll('button,input[type=submit]');
    for(var j=0;j<bs.length;j++){
      var tx=(bs[j].innerText||bs[j].value||'').trim();
      if(tx.indexOf('登录')>=0){hit=bs[j];break;}
      if(!hit)hit=bs[j];
    }
    window.__nv_done=1;
    if(hit&&hit.click){hit.click();return 'click';}
    var f=doc.querySelector('form');
    if(f&&f.requestSubmit){f.requestSubmit();return 'submit';}
    if(f){f.submit();return 'submit';}
    return 'nobtn';
  }catch(e){return 'err:'+e.message;}
})()
''';
  }

  /// 判定「已经进到内网」：地址里有 /https/ 或 /http/ 隧道段，或者已经落到
  /// 网关自己的门户（/portal），且不再停在登录页。
  ///
  /// 真机实测：登录成功后落点是 `https://webvpn.hunau.edu.cn/portal/index.html?p=/portal`
  /// 这种不带 /https/ 的门户地址，只认隧道段会一直卡在「等待放行」。
  void _check(String url) {
    if (!mounted || _done || url.isEmpty) return;
    if (url != _here) setState(() => _here = url);
    final tunnel = url.contains('/https/') ||
        url.contains('/http/') ||
        url.contains('/portal');
    final atLogin = url.contains('/login') || url.contains('cas/login');
    if (tunnel && !atLogin) {
      _done = true;
      _poll?.cancel();
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('登录校园 VPN'),
        actions: [
          IconButton(
            tooltip: '重新加载',
            onPressed: () {
              _submitted = false;
              _autoTries = 0;
              _c.loadRequest(Uri.parse(_entry));
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: Pal.paperAlt,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Text(
              '$_status\n'
              '账号由 App 自己填，你不用输。如果停在这一页，可以直接在上面输入。',
              style: const TextStyle(
                fontSize: 12,
                color: Pal.inkSoft,
                height: 1.6,
              ),
            ),
          ),
          Expanded(child: WebViewWidget(controller: _c)),
        ],
      ),
    );
  }
}
