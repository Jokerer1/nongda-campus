import '../auth/campus_cookie_jar.dart';

class JarBackedCookieStore {
  JarBackedCookieStore(CampusCookieJar jar) {
    throw UnsupportedError('JarBackedCookieStore is not supported on Web.');
  }
}
