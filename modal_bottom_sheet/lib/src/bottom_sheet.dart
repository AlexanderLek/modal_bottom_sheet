// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:modal_bottom_sheet/src/utils/scroll_to_top_status_bar.dart';

import 'package:modal_bottom_sheet/src/utils/bottom_sheet_suspended_curve.dart';

const Curve _decelerateEasing = Cubic(0.0, 0.0, 0.2, 1.0);

const Duration _bottomSheetDuration = Duration(milliseconds: 400);
const double _minFlingVelocity = 500.0;
const double _closeProgressThreshold = 0.6;
const double _willPopThreshold = 0.8;

typedef WidgetWithChildBuilder = Widget Function(
    BuildContext context, Animation<double> animation, Widget child);

/// A custom bottom sheet.
///
/// The [ModalBottomSheet] widget itself is rarely used directly. Instead, prefer to
/// create a modal bottom sheet with [showMaterialModalBottomSheet].
///
/// See also:
///
///  * [showMaterialModalBottomSheet] which can be used to display a modal bottom
///    sheet with Material appareance.
///  * [showCupertinoModalBottomSheet] which can be used to display a modal bottom
///    sheet with Cupertino appareance.
class ModalBottomSheet extends StatefulWidget {
  /// Creates a bottom sheet.
  const ModalBottomSheet({
    super.key,
    required this.animationController,
    this.animationCurve,
    this.enableDrag = true,
    this.containerBuilder,
    this.bounce = true,
    this.shouldClose,
    required this.scrollController,
    required this.expanded,
    required this.onClosing,
    required this.child,
    this.minFlingVelocity = _minFlingVelocity,
    double? closeProgressThreshold,
    @Deprecated('Use preventPopThreshold instead') double? willPopThreshold,
    double? preventPopThreshold,
  })  : preventPopThreshold =
            preventPopThreshold ?? willPopThreshold ?? _willPopThreshold,
        closeProgressThreshold =
            closeProgressThreshold ?? _closeProgressThreshold;

  /// The closeProgressThreshold parameter
  /// specifies when the bottom sheet will be dismissed when user drags it.
  final double closeProgressThreshold;

  /// The animation controller that controls the bottom sheet's entrance and
  /// exit animations.
  ///
  /// The BottomSheet widget will manipulate the position of this animation, it
  /// is not just a passive observer.
  final AnimationController animationController;

  /// The curve used by the animation showing and dismissing the bottom sheet.
  ///
  /// If no curve is provided it falls back to `decelerateEasing`.
  final Curve? animationCurve;

  /// Allows the bottom sheet to  go beyond the top bound of the content,
  /// but then bounce the content back to the edge of
  /// the top bound.
  final bool bounce;

  // Force the widget to fill the maximum size of the viewport
  // or if false it will fit to the content of the widget
  final bool expanded;

  final WidgetWithChildBuilder? containerBuilder;

  /// Called when the bottom sheet begins to close.
  ///
  /// A bottom sheet might be prevented from closing (e.g., by user
  /// interaction) even after this callback is called. For this reason, this
  /// callback might be call multiple times for a given bottom sheet.
  final Function() onClosing;

  // If shouldClose is null is ignored.
  // If returns true => The dialog closes
  // If returns false => The dialog cancels close
  // Notice that if shouldClose is not null, the dialog will go back to the
  // previous position until the function is solved
  final Future<bool> Function()? shouldClose;

  /// A builder for the contents of the sheet.
  ///
  final Widget child;

  /// If true, the bottom sheet can be dragged up and down and dismissed by
  /// swiping downwards.
  ///
  /// Default is true.
  final bool enableDrag;

  final ScrollController scrollController;

  /// The minFlingVelocity parameter
  /// Determines how fast the sheet should be flinged before closing.
  final double minFlingVelocity;

  /// The preventPopThreshold parameter
  /// Determines how far the sheet should be flinged before closing.
  final double preventPopThreshold;

  @override
  ModalBottomSheetState createState() => ModalBottomSheetState();

  /// Creates an [AnimationController] suitable for a
  /// [ModalBottomSheet.animationController].
  ///
  /// This API available as a convenience for a Material compliant bottom sheet
  /// animation. If alternative animation durations are required, a different
  /// animation controller could be provided.
  static AnimationController createAnimationController(
    TickerProvider vsync, {
    Duration? duration,
  }) {
    return AnimationController(
      duration: duration ?? _bottomSheetDuration,
      debugLabel: 'BottomSheet',
      vsync: vsync,
    );
  }
}

class ModalBottomSheetState extends State<ModalBottomSheet>
    with TickerProviderStateMixin {
  final GlobalKey _childKey = GlobalKey(debugLabel: 'BottomSheet child');
  final Set<int> _activePointers = <int>{};
  final Map<int, Offset> _lastPointerPositions = <int, Offset>{};

  ScrollController get _scrollController => widget.scrollController;

  late AnimationController _bounceDragController;

  double? get _childHeight {
    final childContext = _childKey.currentContext;
    final renderBox = childContext?.findRenderObject() as RenderBox;
    return renderBox.size.height;
  }

  bool get _dismissUnderway =>
      widget.animationController.status == AnimationStatus.reverse;

  // Detect if user is dragging.
  // Used on NotificationListener to detect if ScrollNotifications are
  // before or after the user stop dragging
  bool isDragging = false;
  bool get _isPointerDown => _activePointers.isNotEmpty;
  bool _sheetDragActive = false;
  bool _scrollHandoffActive = false;
  bool _innerScrollProxyActive = false;

  bool get hasReachedWillPopThreshold =>
      widget.animationController.value < _willPopThreshold;

  bool get hasReachedCloseThreshold =>
      widget.animationController.value < widget.closeProgressThreshold;

  void _close() {
    isDragging = false;
    _sheetDragActive = false;
    _scrollHandoffActive = false;
    _innerScrollProxyActive = false;
    widget.onClosing();
  }

  void _cancelClose() {
    widget.animationController.forward().then((value) {
      // When using WillPop, animation doesn't end at 1.
      // Check more in detail the problem
      if (!widget.animationController.isCompleted) {
        widget.animationController.value = 1;
      }
    });
    _bounceDragController.reverse();
  }

  bool _isCheckingShouldClose = false;

  FutureOr<bool> shouldClose() async {
    if (_isCheckingShouldClose) return false;
    if (widget.shouldClose == null) return false;
    _isCheckingShouldClose = true;
    final result = await widget.shouldClose?.call();
    _isCheckingShouldClose = false;
    return result ?? false;
  }

  ParametricCurve<double> animationCurve = Curves.linear;

  void _handleDragUpdate(double primaryDelta) async {
    animationCurve = Curves.linear;
    assert(widget.enableDrag, 'Dragging is disabled');

    if (_dismissUnderway) return;
    isDragging = true;
    if (primaryDelta > 0 && _scrollHandoffActive) {
      _sheetDragActive = true;
    }

    final progress = primaryDelta / (_childHeight ?? primaryDelta);

    if (widget.shouldClose != null && hasReachedWillPopThreshold) {
      _cancelClose();
      final canClose = await shouldClose();
      if (canClose) {
        _close();
        return;
      } else {
        _cancelClose();
      }
    }

    // Bounce top
    final bounce = widget.bounce == true;
    final shouldBounce = _bounceDragController.value > 0;
    final isBouncing = (widget.animationController.value - progress) > 1;
    if (bounce && (shouldBounce || isBouncing)) {
      _bounceDragController.value -= progress * 10;
      return;
    }

    widget.animationController.value -= progress;
  }

  void _handleDragEnd(double velocity) async {
    assert(widget.enableDrag, 'Dragging is disabled');

    animationCurve = BottomSheetSuspendedCurve(
      widget.animationController.value,
      curve: _defaultCurve,
    );

    if (_dismissUnderway || !isDragging) return;
    isDragging = false;
    _sheetDragActive = false;
    _scrollHandoffActive = false;
    _innerScrollProxyActive = false;
    _bounceDragController.reverse();

    Future<void> tryClose() async {
      if (widget.shouldClose != null) {
        _cancelClose();
        bool canClose = await shouldClose();
        if (canClose) {
          _close();
        }
      } else {
        _close();
      }
    }

    // If speed is bigger than _minFlingVelocity try to close it
    if (velocity > widget.minFlingVelocity) {
      tryClose();
    } else if (hasReachedCloseThreshold) {
      if (widget.animationController.value > 0.0) {
        widget.animationController.fling(velocity: -1.0);
      }
      tryClose();
    } else {
      _cancelClose();
    }
  }

  // As we cannot access the dragGesture detector of the scroll view
  // we can not know the DragDownDetails and therefore the end velocity.
  // VelocityTracker it is used to calculate the end velocity  of the scroll
  // when user is trying to close the modal by dragging
  VelocityTracker? _velocityTracker;
  DateTime? _startTime;
  double? _pendingDragEndVelocity;
  ScrollHoldController? _innerScrollHoldController;

  void _updateInnerScrollLock(bool shouldLock, ScrollPosition scrollPosition) {
    if (shouldLock) {
      _innerScrollHoldController ??= scrollPosition.hold(() {});
      return;
    }
    _innerScrollHoldController?.cancel();
    _innerScrollHoldController = null;
  }

  void _resetVelocityTracking() {
    _velocityTracker = null;
    _startTime = null;
    _pendingDragEndVelocity = null;
  }

  void _proxyInnerScrollFromPointerDelta(
    ScrollPosition scrollPosition,
    double dy,
  ) {
    final scrollDelta =
        scrollPosition.axisDirection == AxisDirection.down ? -dy : dy;
    if (scrollDelta == 0) return;

    final nextPixels = (scrollPosition.pixels + scrollDelta).clamp(
      scrollPosition.minScrollExtent,
      scrollPosition.maxScrollExtent,
    );
    if (nextPixels != scrollPosition.pixels) {
      scrollPosition.jumpTo(nextPixels.toDouble());
    }
  }

  bool get _isSheetExpandedForHandoff =>
      widget.animationController.value >= 0.98 ||
      _bounceDragController.value > 0;

  ScrollPosition? _resolveScrollPosition() {
    if (!_scrollController.hasClients) return null;
    final positions = _scrollController.positions;
    if (positions.length == 1) {
      return positions.first;
    }
    return positions.firstWhere(
      (p) => p.isScrollingNotifier.value,
      orElse: () => positions.first,
    );
  }

  bool _proxyInnerScrollIfSheetExpanded(double dy) {
    if (dy >= 0 || !_isSheetExpandedForHandoff) {
      return false;
    }
    final scrollPosition = _resolveScrollPosition();
    if (scrollPosition == null || scrollPosition.axis == Axis.horizontal) {
      return false;
    }
    _innerScrollProxyActive = true;
    _scrollHandoffActive = true;
    _sheetDragActive = false;
    _updateInnerScrollLock(false, scrollPosition);
    _proxyInnerScrollFromPointerDelta(scrollPosition, dy);
    return true;
  }

  bool get _shouldFinalizeFromPointerLifecycle =>
      _scrollHandoffActive ||
      _sheetDragActive ||
      _pendingDragEndVelocity != null ||
      _innerScrollHoldController != null;

  void _finalizeDragIfNeeded([double? velocity]) {
    if (!isDragging) {
      _resetVelocityTracking();
      _innerScrollProxyActive = false;
      if (_scrollController.hasClients) {
        _updateInnerScrollLock(false, _scrollController.position);
      }
      return;
    }
    final trackedVelocity =
        _velocityTracker?.getVelocity().pixelsPerSecond.dy ?? 0;
    final endVelocity = velocity ?? _pendingDragEndVelocity ?? trackedVelocity;
    _resetVelocityTracking();
    if (_scrollController.hasClients) {
      _updateInnerScrollLock(false, _scrollController.position);
    }
    _handleDragEnd(endVelocity);
  }

  void _handleScrollUpdate(ScrollNotification notification) {
    assert(notification.context != null);
    //Check if scrollController is used
    final scrollPosition = _resolveScrollPosition();
    if (scrollPosition == null) return;

    if (scrollPosition.axis == Axis.horizontal) return;

    final isScrollReversed = scrollPosition.axisDirection == AxisDirection.down;
    final offset = isScrollReversed
        ? scrollPosition.pixels
        : scrollPosition.maxScrollExtent - scrollPosition.pixels;

    if (offset <= 0 || _sheetDragActive) {
      // Clamping Scroll Physics end with a ScrollEndNotification with a DragEndDetail class
      // while Bouncing Scroll Physics or other physics that Overflow don't return a drag end info

      // We use the velocity from DragEndDetail in case it is available
      if (notification is ScrollEndNotification) {
        final dragDetails = notification.dragDetails;
        if (dragDetails != null) {
          final velocity = dragDetails.primaryVelocity ?? 0;
          if (_isPointerDown) {
            _pendingDragEndVelocity = velocity;
          } else {
            _finalizeDragIfNeeded(velocity);
          }
          return;
        }
      }

      // Otherwise the calculate the velocity with a VelocityTracker
      if (_velocityTracker == null) {
        final pointerKind = defaultPointerDeviceKind(context);
        _velocityTracker = VelocityTracker.withKind(pointerKind);
        _startTime = DateTime.now();
      }

      DragUpdateDetails? dragDetails;
      if (notification is ScrollUpdateNotification) {
        dragDetails = notification.dragDetails;
      }
      if (notification is OverscrollNotification) {
        dragDetails = notification.dragDetails;
      }
      assert(_velocityTracker != null);
      assert(_startTime != null);
      final startTime = _startTime!;
      final velocityTracker = _velocityTracker!;
      if (dragDetails != null) {
        if (_sheetDragActive && _isPointerDown) {
          return;
        }
        if (offset <= 0 && dragDetails.delta.dy > 0) {
          _scrollHandoffActive = true;
        }
        if (!_sheetDragActive && !(offset <= 0 && dragDetails.delta.dy > 0)) {
          return;
        }
        final duration = DateTime.now().difference(startTime);
        velocityTracker.addPosition(duration, Offset(0, offset));
        _handleDragUpdate(dragDetails.delta.dy);
      } else if (isDragging && !_isPointerDown) {
        _finalizeDragIfNeeded();
      }
    }
  }

  Curve get _defaultCurve => widget.animationCurve ?? _decelerateEasing;

  @override
  void initState() {
    animationCurve = _defaultCurve;
    _bounceDragController =
        AnimationController(vsync: this, duration: Duration(milliseconds: 300));

    // Todo: Check if we can remove scroll Controller
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    final bounceAnimation = CurvedAnimation(
      parent: _bounceDragController,
      curve: Curves.easeOutSine,
    );

    var child = widget.child;
    if (widget.containerBuilder != null) {
      child = widget.containerBuilder!(
        context,
        widget.animationController,
        child,
      );
    }

    child = AnimatedBuilder(
      animation: widget.animationController,
      builder: (context, Widget? child) {
        assert(child != null);
        final animationValue = animationCurve.transform(
          widget.animationController.value,
        );

        final draggableChild = !widget.enableDrag
            ? child
            : KeyedSubtree(
                key: _childKey,
                child: AnimatedBuilder(
                  animation: bounceAnimation,
                  builder: (context, _) => CustomSingleChildLayout(
                    delegate: _CustomBottomSheetLayout(bounceAnimation.value),
                    child: GestureDetector(
                      onVerticalDragUpdate: (details) {
                        if (_proxyInnerScrollIfSheetExpanded(
                            details.delta.dy)) {
                          return;
                        }
                        if (_scrollHandoffActive) {
                          final scrollPosition = _resolveScrollPosition();
                          if (scrollPosition == null) return;
                          if ((_innerScrollProxyActive ||
                                  (_sheetDragActive &&
                                      _isSheetExpandedForHandoff)) &&
                              details.delta.dy < 0) {
                            _innerScrollProxyActive = true;
                            _proxyInnerScrollFromPointerDelta(
                              scrollPosition,
                              details.delta.dy,
                            );
                          }
                          return;
                        }
                        _handleDragUpdate(details.delta.dy);
                      },
                      onVerticalDragEnd: (details) {
                        if (_scrollHandoffActive) return;
                        _handleDragEnd(details.primaryVelocity ?? 0);
                      },
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (ScrollNotification notification) {
                          _handleScrollUpdate(notification);
                          return false;
                        },
                        child: Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (event) {
                            _activePointers.add(event.pointer);
                            _lastPointerPositions[event.pointer] =
                                event.position;
                          },
                          onPointerMove: (event) {
                            final lastPosition =
                                _lastPointerPositions[event.pointer] ??
                                    event.position;
                            _lastPointerPositions[event.pointer] =
                                event.position;
                            final dy = event.position.dy - lastPosition.dy;

                            final scrollPosition = _resolveScrollPosition();
                            if (scrollPosition == null) return;
                            final isScrollReversed =
                                scrollPosition.axisDirection ==
                                    AxisDirection.down;
                            final offset = isScrollReversed
                                ? scrollPosition.pixels
                                : scrollPosition.maxScrollExtent -
                                    scrollPosition.pixels;

                            if (_innerScrollProxyActive) {
                              _proxyInnerScrollFromPointerDelta(
                                scrollPosition,
                                dy,
                              );
                              if (offset <= 0 && dy > 0) {
                                _innerScrollProxyActive = false;
                                _scrollHandoffActive = true;
                                _sheetDragActive = true;
                              } else {
                                return;
                              }
                            }

                            // Fallback: when inner scroll notifications are delayed/missed,
                            // bootstrap handoff directly from pointer movement at top edge.
                            if (!_scrollHandoffActive &&
                                offset <= 0 &&
                                dy > 0 &&
                                !_sheetDragActive) {
                              _scrollHandoffActive = true;
                            }

                            if (_scrollHandoffActive &&
                                (_sheetDragActive || (offset <= 0 && dy > 0))) {
                              final shouldLockInnerScroll = _sheetDragActive &&
                                  widget.animationController.value < 1.0 &&
                                  dy < 0;
                              _updateInnerScrollLock(
                                shouldLockInnerScroll,
                                scrollPosition,
                              );

                              if (_velocityTracker == null) {
                                final pointerKind =
                                    defaultPointerDeviceKind(context);
                                _velocityTracker =
                                    VelocityTracker.withKind(pointerKind);
                                _startTime = DateTime.now();
                              }
                              _velocityTracker?.addPosition(
                                event.timeStamp,
                                event.position,
                              );
                              _handleDragUpdate(dy);

                              if (_sheetDragActive &&
                                  _isSheetExpandedForHandoff) {
                                isDragging = false;
                                _sheetDragActive = false;
                                _scrollHandoffActive = true;
                                _innerScrollProxyActive = true;
                                _updateInnerScrollLock(false, scrollPosition);
                              }
                            }
                          },
                          onPointerUp: (event) {
                            _activePointers.remove(event.pointer);
                            _lastPointerPositions.remove(event.pointer);
                            if (!_isPointerDown &&
                                _shouldFinalizeFromPointerLifecycle) {
                              _finalizeDragIfNeeded();
                            }
                          },
                          onPointerCancel: (event) {
                            _activePointers.remove(event.pointer);
                            _lastPointerPositions.remove(event.pointer);
                            if (!_isPointerDown &&
                                _shouldFinalizeFromPointerLifecycle) {
                              _finalizeDragIfNeeded();
                            }
                          },
                          child: child!,
                        ),
                      ),
                    ),
                  ),
                ),
              );
        return ClipRect(
          child: CustomSingleChildLayout(
            delegate: _ModalBottomSheetLayout(
              animationValue,
              widget.expanded,
            ),
            child: draggableChild,
          ),
        );
      },
      child: RepaintBoundary(child: child),
    );

    return StatusBarGestureDetector(
      child: child,
      onTap: (context) {
        _scrollController.animateTo(
          0.0,
          duration: const Duration(milliseconds: 1000),
          curve: Curves.easeOutCirc,
        );
      },
    );
  }
}

class _ModalBottomSheetLayout extends SingleChildLayoutDelegate {
  _ModalBottomSheetLayout(this.progress, this.expand);

  final double progress;
  final bool expand;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(
      minWidth: constraints.maxWidth,
      maxWidth: constraints.maxWidth,
      minHeight: expand ? constraints.maxHeight : 0,
      maxHeight: expand ? constraints.maxHeight : constraints.minHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    return Offset(0.0, size.height - childSize.height * progress);
  }

  @override
  bool shouldRelayout(_ModalBottomSheetLayout oldDelegate) {
    return progress != oldDelegate.progress;
  }
}

class _CustomBottomSheetLayout extends SingleChildLayoutDelegate {
  _CustomBottomSheetLayout(this.progress);

  final double progress;
  double? childHeight;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(
      minWidth: constraints.maxWidth,
      maxWidth: constraints.maxWidth,
      minHeight: constraints.minHeight,
      maxHeight: constraints.maxHeight + progress * 8,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    childHeight ??= childSize.height;
    return Offset(0.0, size.height - childSize.height);
  }

  @override
  bool shouldRelayout(_CustomBottomSheetLayout oldDelegate) {
    if (progress != oldDelegate.progress) {
      childHeight = oldDelegate.childHeight;
      return true;
    }
    return false;
  }
}

// Checks the device input type as per the OS installed in it
// Mobile platforms will be default to `touch` while desktop will do to `mouse`
// Used with VelocityTracker
// https://github.com/flutter/flutter/pull/64267#issuecomment-694196304
PointerDeviceKind defaultPointerDeviceKind(BuildContext context) {
  final platform = Theme.of(context).platform; // ?? defaultTargetPlatform;
  switch (platform) {
    case TargetPlatform.iOS:
    case TargetPlatform.android:
      return PointerDeviceKind.touch;
    case TargetPlatform.linux:
    case TargetPlatform.macOS:
    case TargetPlatform.windows:
      return PointerDeviceKind.mouse;
    case TargetPlatform.fuchsia:
      return PointerDeviceKind.unknown;
  }
}
