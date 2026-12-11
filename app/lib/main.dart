import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const YggdrasilApp());
}

/// Placeholder shell; replaced when the review screens are wired in.
class YggdrasilApp extends StatelessWidget {
  const YggdrasilApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'Yggdrasil',
      home: Scaffold(body: Center(child: Text('Yggdrasil'))),
    );
  }
}
