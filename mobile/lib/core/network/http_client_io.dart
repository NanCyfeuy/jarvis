import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Uvicorn closes a connection that was idle for 5 seconds. A request sent on it
/// at that moment fails, so the app drops idle connections earlier than that.
http.Client createHttpClient() =>
    IOClient(HttpClient()..idleTimeout = const Duration(seconds: 3));
