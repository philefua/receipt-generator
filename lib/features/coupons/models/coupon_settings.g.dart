// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'coupon_settings.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class CouponSettingsAdapter extends TypeAdapter<CouponSettings> {
  @override
  final int typeId = 17;

  @override
  CouponSettings read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return CouponSettings(
      receiptCouponPercent: fields[0] == null ? 5.0 : fields[0] as double,
      couponPrefix: fields[1] == null ? 'CPN' : fields[1] as String,
      couponValidityDays: fields[2] == null ? 21 : fields[2] as int,
    );
  }

  @override
  void write(BinaryWriter writer, CouponSettings obj) {
    writer
      ..writeByte(3)
      ..writeByte(0)
      ..write(obj.receiptCouponPercent)
      ..writeByte(1)
      ..write(obj.couponPrefix)
      ..writeByte(2)
      ..write(obj.couponValidityDays);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CouponSettingsAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
