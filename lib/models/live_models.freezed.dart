// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'live_models.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$LiveRecording {

/// Null until saved, and on the web, which does not save.
 String? get id; DateTime get startedAt;/// The force an attempt starts above.
 double get thresholdKg;/// Every 0.1 s as its lowest and highest force: the latest seconds while
/// recording, and since the start once finished.
 List<FlSpot> get trace;/// The highest force since the start or the last reset, and when.
 FlSpot? get peak;/// The ended attempts, in order.
 List<Attempt> get attempts;/// Indexes of the [attempts] the user left out, whose samples stay.
 Set<int> get ignored;/// The attempt still pulling, while recording.
 Attempt? get attempt;/// Every sample, timed since the start, once finished.
 List<WeightMeasurement> get samples;
/// Create a copy of LiveRecording
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LiveRecordingCopyWith<LiveRecording> get copyWith => _$LiveRecordingCopyWithImpl<LiveRecording>(this as LiveRecording, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as LiveRecording;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LiveRecording&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.startedAt, _this.startedAt) || other.startedAt == _this.startedAt)&&(identical(other.thresholdKg, _this.thresholdKg) || other.thresholdKg == _this.thresholdKg)&&const DeepCollectionEquality().equals(other.trace, _this.trace)&&(identical(other.peak, _this.peak) || other.peak == _this.peak)&&const DeepCollectionEquality().equals(other.attempts, _this.attempts)&&const DeepCollectionEquality().equals(other.ignored, _this.ignored)&&(identical(other.attempt, _this.attempt) || other.attempt == _this.attempt)&&const DeepCollectionEquality().equals(other.samples, _this.samples));
}


@override
int get hashCode {
  final _this = this as LiveRecording;
  return Object.hash(runtimeType,_this.id,_this.startedAt,_this.thresholdKg,const DeepCollectionEquality().hash(_this.trace),_this.peak,const DeepCollectionEquality().hash(_this.attempts),const DeepCollectionEquality().hash(_this.ignored),_this.attempt,const DeepCollectionEquality().hash(_this.samples));
}

@override
String toString() {
  final _this = this as LiveRecording;
  return 'LiveRecording(id: ${_this.id}, startedAt: ${_this.startedAt}, thresholdKg: ${_this.thresholdKg}, trace: ${_this.trace}, peak: ${_this.peak}, attempts: ${_this.attempts}, ignored: ${_this.ignored}, attempt: ${_this.attempt}, samples: ${_this.samples})';
}


}

/// @nodoc
abstract mixin class $LiveRecordingCopyWith<$Res>  {
  factory $LiveRecordingCopyWith(LiveRecording value, $Res Function(LiveRecording) _then) = _$LiveRecordingCopyWithImpl;
@useResult
$Res call({
 String? id, DateTime startedAt, double thresholdKg, List<FlSpot> trace, FlSpot? peak, List<Attempt> attempts, Set<int> ignored, Attempt? attempt, List<WeightMeasurement> samples
});




}
/// @nodoc
class _$LiveRecordingCopyWithImpl<$Res>
    implements $LiveRecordingCopyWith<$Res> {
  _$LiveRecordingCopyWithImpl(this._self, this._then);

  final LiveRecording _self;
  final $Res Function(LiveRecording) _then;

/// Create a copy of LiveRecording
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = freezed,Object? startedAt = null,Object? thresholdKg = null,Object? trace = null,Object? peak = freezed,Object? attempts = null,Object? ignored = null,Object? attempt = freezed,Object? samples = null,}) {
  return _then(LiveRecording(
id: freezed == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String?,startedAt: null == startedAt ? _self.startedAt : startedAt // ignore: cast_nullable_to_non_nullable
as DateTime,thresholdKg: null == thresholdKg ? _self.thresholdKg : thresholdKg // ignore: cast_nullable_to_non_nullable
as double,trace: null == trace ? _self.trace : trace // ignore: cast_nullable_to_non_nullable
as List<FlSpot>,peak: freezed == peak ? _self.peak : peak // ignore: cast_nullable_to_non_nullable
as FlSpot?,attempts: null == attempts ? _self.attempts : attempts // ignore: cast_nullable_to_non_nullable
as List<Attempt>,ignored: null == ignored ? _self.ignored : ignored // ignore: cast_nullable_to_non_nullable
as Set<int>,attempt: freezed == attempt ? _self.attempt : attempt // ignore: cast_nullable_to_non_nullable
as Attempt?,samples: null == samples ? _self.samples : samples // ignore: cast_nullable_to_non_nullable
as List<WeightMeasurement>,
  ));
}

}


/// Adds pattern-matching-related methods to [LiveRecording].
extension LiveRecordingPatterns on LiveRecording {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _LiveRecording value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _LiveRecording() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _LiveRecording value)  $default,){
final _that = this;
switch (_that) {
case _LiveRecording():
return $default(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _LiveRecording value)?  $default,){
final _that = this;
switch (_that) {
case _LiveRecording() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String? id,  DateTime startedAt,  double thresholdKg,  List<FlSpot> trace,  FlSpot? peak,  List<Attempt> attempts,  Set<int> ignored,  Attempt? attempt,  List<WeightMeasurement> samples)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _LiveRecording() when $default != null:
return $default(_that.id,_that.startedAt,_that.thresholdKg,_that.trace,_that.peak,_that.attempts,_that.ignored,_that.attempt,_that.samples);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String? id,  DateTime startedAt,  double thresholdKg,  List<FlSpot> trace,  FlSpot? peak,  List<Attempt> attempts,  Set<int> ignored,  Attempt? attempt,  List<WeightMeasurement> samples)  $default,) {final _that = this;
switch (_that) {
case _LiveRecording():
return $default(_that.id,_that.startedAt,_that.thresholdKg,_that.trace,_that.peak,_that.attempts,_that.ignored,_that.attempt,_that.samples);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String? id,  DateTime startedAt,  double thresholdKg,  List<FlSpot> trace,  FlSpot? peak,  List<Attempt> attempts,  Set<int> ignored,  Attempt? attempt,  List<WeightMeasurement> samples)?  $default,) {final _that = this;
switch (_that) {
case _LiveRecording() when $default != null:
return $default(_that.id,_that.startedAt,_that.thresholdKg,_that.trace,_that.peak,_that.attempts,_that.ignored,_that.attempt,_that.samples);case _:
  return null;

}
}

}

/// @nodoc


class _LiveRecording implements LiveRecording {
  const _LiveRecording({this.id, required this.startedAt, required this.thresholdKg,  List<FlSpot> trace = const [], this.peak,  List<Attempt> attempts = const [],  Set<int> ignored = const {}, this.attempt,  List<WeightMeasurement> samples = const []}): _trace = trace,_attempts = attempts,_ignored = ignored,_samples = samples;
  

/// Null until saved, and on the web, which does not save.
@override final  String? id;
@override final  DateTime startedAt;
/// The force an attempt starts above.
@override final  double thresholdKg;
/// Every 0.1 s as its lowest and highest force: the latest seconds while
/// recording, and since the start once finished.
 final  List<FlSpot> _trace;
/// Every 0.1 s as its lowest and highest force: the latest seconds while
/// recording, and since the start once finished.
@override@JsonKey() List<FlSpot> get trace {
  if (_trace is EqualUnmodifiableListView) return _trace;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_trace);
}

/// The highest force since the start or the last reset, and when.
@override final  FlSpot? peak;
/// The ended attempts, in order.
 final  List<Attempt> _attempts;
/// The ended attempts, in order.
@override@JsonKey() List<Attempt> get attempts {
  if (_attempts is EqualUnmodifiableListView) return _attempts;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_attempts);
}

/// Indexes of the [attempts] the user left out, whose samples stay.
 final  Set<int> _ignored;
/// Indexes of the [attempts] the user left out, whose samples stay.
@override@JsonKey() Set<int> get ignored {
  if (_ignored is EqualUnmodifiableSetView) return _ignored;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableSetView(_ignored);
}

/// The attempt still pulling, while recording.
@override final  Attempt? attempt;
/// Every sample, timed since the start, once finished.
 final  List<WeightMeasurement> _samples;
/// Every sample, timed since the start, once finished.
@override@JsonKey() List<WeightMeasurement> get samples {
  if (_samples is EqualUnmodifiableListView) return _samples;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_samples);
}


/// Create a copy of LiveRecording
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$LiveRecordingCopyWith<_LiveRecording> get copyWith => __$LiveRecordingCopyWithImpl<_LiveRecording>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _LiveRecording&&(identical(other.id, id) || other.id == id)&&(identical(other.startedAt, startedAt) || other.startedAt == startedAt)&&(identical(other.thresholdKg, thresholdKg) || other.thresholdKg == thresholdKg)&&const DeepCollectionEquality().equals(other.trace, _trace)&&(identical(other.peak, peak) || other.peak == peak)&&const DeepCollectionEquality().equals(other.attempts, _attempts)&&const DeepCollectionEquality().equals(other.ignored, _ignored)&&(identical(other.attempt, attempt) || other.attempt == attempt)&&const DeepCollectionEquality().equals(other.samples, _samples));
}


@override
int get hashCode {
    return Object.hash(runtimeType,id,startedAt,thresholdKg,const DeepCollectionEquality().hash(_trace),peak,const DeepCollectionEquality().hash(_attempts),const DeepCollectionEquality().hash(_ignored),attempt,const DeepCollectionEquality().hash(_samples));
}

@override
String toString() {
    return 'LiveRecording(id: $id, startedAt: $startedAt, thresholdKg: $thresholdKg, trace: $trace, peak: $peak, attempts: $attempts, ignored: $ignored, attempt: $attempt, samples: $samples)';
}


}

/// @nodoc
abstract mixin class _$LiveRecordingCopyWith<$Res> implements $LiveRecordingCopyWith<$Res> {
  factory _$LiveRecordingCopyWith(_LiveRecording value, $Res Function(_LiveRecording) _then) = __$LiveRecordingCopyWithImpl;
@override @useResult
$Res call({
 String? id, DateTime startedAt, double thresholdKg, List<FlSpot> trace, FlSpot? peak, List<Attempt> attempts, Set<int> ignored, Attempt? attempt, List<WeightMeasurement> samples
});




}
/// @nodoc
class __$LiveRecordingCopyWithImpl<$Res>
    implements _$LiveRecordingCopyWith<$Res> {
  __$LiveRecordingCopyWithImpl(this._self, this._then);

  final _LiveRecording _self;
  final $Res Function(_LiveRecording) _then;

/// Create a copy of LiveRecording
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = freezed,Object? startedAt = null,Object? thresholdKg = null,Object? trace = null,Object? peak = freezed,Object? attempts = null,Object? ignored = null,Object? attempt = freezed,Object? samples = null,}) {
  return _then(_LiveRecording(
id: freezed == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String?,startedAt: null == startedAt ? _self.startedAt : startedAt // ignore: cast_nullable_to_non_nullable
as DateTime,thresholdKg: null == thresholdKg ? _self.thresholdKg : thresholdKg // ignore: cast_nullable_to_non_nullable
as double,trace: null == trace ? _self._trace : trace // ignore: cast_nullable_to_non_nullable
as List<FlSpot>,peak: freezed == peak ? _self.peak : peak // ignore: cast_nullable_to_non_nullable
as FlSpot?,attempts: null == attempts ? _self._attempts : attempts // ignore: cast_nullable_to_non_nullable
as List<Attempt>,ignored: null == ignored ? _self._ignored : ignored // ignore: cast_nullable_to_non_nullable
as Set<int>,attempt: freezed == attempt ? _self.attempt : attempt // ignore: cast_nullable_to_non_nullable
as Attempt?,samples: null == samples ? _self._samples : samples // ignore: cast_nullable_to_non_nullable
as List<WeightMeasurement>,
  ));
}


}

/// @nodoc
mixin _$LiveState {

/// Waiting for the device to measure, before recording.
 bool get starting; bool get recording;/// The running recording, or the finished one shown: the latest, or a
/// saved one opened.
 LiveRecording? get current;/// Why the latest recording could not be saved.
 String? get saveError;/// The calibrated range in kg, when the peak of the recording just
/// finished is outside it.
 ({double max, double min,})? get missedRange;/// Whether [current] was exported since it finished.
 bool get exported;
/// Create a copy of LiveState
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LiveStateCopyWith<LiveState> get copyWith => _$LiveStateCopyWithImpl<LiveState>(this as LiveState, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as LiveState;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LiveState&&(identical(other.starting, _this.starting) || other.starting == _this.starting)&&(identical(other.recording, _this.recording) || other.recording == _this.recording)&&(identical(other.current, _this.current) || other.current == _this.current)&&(identical(other.saveError, _this.saveError) || other.saveError == _this.saveError)&&(identical(other.missedRange, _this.missedRange) || other.missedRange == _this.missedRange)&&(identical(other.exported, _this.exported) || other.exported == _this.exported));
}


@override
int get hashCode {
  final _this = this as LiveState;
  return Object.hash(runtimeType,_this.starting,_this.recording,_this.current,_this.saveError,_this.missedRange,_this.exported);
}

@override
String toString() {
  final _this = this as LiveState;
  return 'LiveState(starting: ${_this.starting}, recording: ${_this.recording}, current: ${_this.current}, saveError: ${_this.saveError}, missedRange: ${_this.missedRange}, exported: ${_this.exported})';
}


}

/// @nodoc
abstract mixin class $LiveStateCopyWith<$Res>  {
  factory $LiveStateCopyWith(LiveState value, $Res Function(LiveState) _then) = _$LiveStateCopyWithImpl;
@useResult
$Res call({
 bool starting, bool recording, LiveRecording? current, String? saveError, ({double max, double min,})? missedRange, bool exported
});


$LiveRecordingCopyWith<$Res>? get current;

}
/// @nodoc
class _$LiveStateCopyWithImpl<$Res>
    implements $LiveStateCopyWith<$Res> {
  _$LiveStateCopyWithImpl(this._self, this._then);

  final LiveState _self;
  final $Res Function(LiveState) _then;

/// Create a copy of LiveState
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? starting = null,Object? recording = null,Object? current = freezed,Object? saveError = freezed,Object? missedRange = freezed,Object? exported = null,}) {
  return _then(LiveState(
starting: null == starting ? _self.starting : starting // ignore: cast_nullable_to_non_nullable
as bool,recording: null == recording ? _self.recording : recording // ignore: cast_nullable_to_non_nullable
as bool,current: freezed == current ? _self.current : current // ignore: cast_nullable_to_non_nullable
as LiveRecording?,saveError: freezed == saveError ? _self.saveError : saveError // ignore: cast_nullable_to_non_nullable
as String?,missedRange: freezed == missedRange ? _self.missedRange : missedRange // ignore: cast_nullable_to_non_nullable
as ({double max, double min,})?,exported: null == exported ? _self.exported : exported // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}
/// Create a copy of LiveState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$LiveRecordingCopyWith<$Res>? get current {
    if (_self.current == null) {
    return null;
  }

  return $LiveRecordingCopyWith<$Res>(_self.current!, (value) {
    return _then(_self.copyWith(current: value));
  });
}
}


/// Adds pattern-matching-related methods to [LiveState].
extension LiveStatePatterns on LiveState {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _LiveState value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _LiveState() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _LiveState value)  $default,){
final _that = this;
switch (_that) {
case _LiveState():
return $default(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _LiveState value)?  $default,){
final _that = this;
switch (_that) {
case _LiveState() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( bool starting,  bool recording,  LiveRecording? current,  String? saveError,  ({double max, double min,})? missedRange,  bool exported)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _LiveState() when $default != null:
return $default(_that.starting,_that.recording,_that.current,_that.saveError,_that.missedRange,_that.exported);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( bool starting,  bool recording,  LiveRecording? current,  String? saveError,  ({double max, double min,})? missedRange,  bool exported)  $default,) {final _that = this;
switch (_that) {
case _LiveState():
return $default(_that.starting,_that.recording,_that.current,_that.saveError,_that.missedRange,_that.exported);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( bool starting,  bool recording,  LiveRecording? current,  String? saveError,  ({double max, double min,})? missedRange,  bool exported)?  $default,) {final _that = this;
switch (_that) {
case _LiveState() when $default != null:
return $default(_that.starting,_that.recording,_that.current,_that.saveError,_that.missedRange,_that.exported);case _:
  return null;

}
}

}

/// @nodoc


class _LiveState implements LiveState {
  const _LiveState({this.starting = false, this.recording = false, this.current, this.saveError, this.missedRange, this.exported = false});
  

/// Waiting for the device to measure, before recording.
@override@JsonKey() final  bool starting;
@override@JsonKey() final  bool recording;
/// The running recording, or the finished one shown: the latest, or a
/// saved one opened.
@override final  LiveRecording? current;
/// Why the latest recording could not be saved.
@override final  String? saveError;
/// The calibrated range in kg, when the peak of the recording just
/// finished is outside it.
@override final  ({double max, double min,})? missedRange;
/// Whether [current] was exported since it finished.
@override@JsonKey() final  bool exported;

/// Create a copy of LiveState
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$LiveStateCopyWith<_LiveState> get copyWith => __$LiveStateCopyWithImpl<_LiveState>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _LiveState&&(identical(other.starting, starting) || other.starting == starting)&&(identical(other.recording, recording) || other.recording == recording)&&(identical(other.current, current) || other.current == current)&&(identical(other.saveError, saveError) || other.saveError == saveError)&&(identical(other.missedRange, missedRange) || other.missedRange == missedRange)&&(identical(other.exported, exported) || other.exported == exported));
}


@override
int get hashCode {
    return Object.hash(runtimeType,starting,recording,current,saveError,missedRange,exported);
}

@override
String toString() {
    return 'LiveState(starting: $starting, recording: $recording, current: $current, saveError: $saveError, missedRange: $missedRange, exported: $exported)';
}


}

/// @nodoc
abstract mixin class _$LiveStateCopyWith<$Res> implements $LiveStateCopyWith<$Res> {
  factory _$LiveStateCopyWith(_LiveState value, $Res Function(_LiveState) _then) = __$LiveStateCopyWithImpl;
@override @useResult
$Res call({
 bool starting, bool recording, LiveRecording? current, String? saveError, ({double max, double min,})? missedRange, bool exported
});


@override $LiveRecordingCopyWith<$Res>? get current;

}
/// @nodoc
class __$LiveStateCopyWithImpl<$Res>
    implements _$LiveStateCopyWith<$Res> {
  __$LiveStateCopyWithImpl(this._self, this._then);

  final _LiveState _self;
  final $Res Function(_LiveState) _then;

/// Create a copy of LiveState
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? starting = null,Object? recording = null,Object? current = freezed,Object? saveError = freezed,Object? missedRange = freezed,Object? exported = null,}) {
  return _then(_LiveState(
starting: null == starting ? _self.starting : starting // ignore: cast_nullable_to_non_nullable
as bool,recording: null == recording ? _self.recording : recording // ignore: cast_nullable_to_non_nullable
as bool,current: freezed == current ? _self.current : current // ignore: cast_nullable_to_non_nullable
as LiveRecording?,saveError: freezed == saveError ? _self.saveError : saveError // ignore: cast_nullable_to_non_nullable
as String?,missedRange: freezed == missedRange ? _self.missedRange : missedRange // ignore: cast_nullable_to_non_nullable
as ({double max, double min,})?,exported: null == exported ? _self.exported : exported // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

/// Create a copy of LiveState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$LiveRecordingCopyWith<$Res>? get current {
    if (_self.current == null) {
    return null;
  }

  return $LiveRecordingCopyWith<$Res>(_self.current!, (value) {
    return _then(_self.copyWith(current: value));
  });
}
}

// dart format on
