import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

import '../auth/campus_cookie_jar.dart';
import 'jar_backed_cookie_store.dart';

Interceptor? createCookieInterceptor(CampusCookieJar cookieJar) =>
    CookieManager(JarBackedCookieStore(cookieJar));
