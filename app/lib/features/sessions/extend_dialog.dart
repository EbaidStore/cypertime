// Extend session dialog.
part of '../../main.dart';

class ExtendDialog extends StatefulWidget {
  const ExtendDialog({super.key});
  @override
  State<ExtendDialog> createState() => _ExtendDialogState();
}

class _ExtendDialogState extends State<ExtendDialog> {
  final controller = TextEditingController(text: '15');

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('تمديد الجلسة'),
    content: TextField(
      controller: controller,
      autofocus: true,
      keyboardType: TextInputType.number,
      decoration: const InputDecoration(labelText: 'دقايق إضافية'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('إلغاء'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          int.tryParse(asciiDigits(controller.text).trim()),
        ),
        child: const Text('مدّد'),
      ),
    ],
  );
}
