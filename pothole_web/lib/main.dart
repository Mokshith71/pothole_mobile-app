import 'package:flutter/material.dart';
import 'screens/camera_screen.dart';

void main() {
  runApp(const PotholeApp());
}

class PotholeApp extends StatelessWidget {
  const PotholeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smart Pothole Detection',
      theme: ThemeData(primarySwatch: Colors.orange, useMaterial3: true),
      home: const CameraScreen(
        // Swap this for your deployed backend URL. When testing on a real
        // phone against a backend running on your dev machine, 'localhost'
        // won't work -- use your machine's LAN IP (e.g. http://192.168.1.5:8000)
        // or an Android emulator's special host alias (http://10.0.2.2:8000).
        apiBaseUrl: 'http://192.168.31.102:8000',
        deviceId: 'phone-1',
      ),
    );
  }
}
