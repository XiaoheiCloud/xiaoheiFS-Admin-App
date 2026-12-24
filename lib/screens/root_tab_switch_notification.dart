import 'package:flutter/widgets.dart';

class RootTabSwitchNotification extends Notification {
  final int tabIndex;

  final String? status;
  RootTabSwitchNotification(this.tabIndex, {this.status});
}
