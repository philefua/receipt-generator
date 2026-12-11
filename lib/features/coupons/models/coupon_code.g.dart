// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'coupon_code.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class CouponCodeAdapter extends TypeAdapter<CouponCode> {
  @override
  final int typeId = 15;

  @override
  CouponCode read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return CouponCode(
      code: fields[0] as String,
      batchId: fields[1] as String,
      discountPercent: fields[2] as double,
      createdAt: fields[3] as DateTime,
      expiresOn: fields[4] as DateTime,
      status: fields[5] == null ? 'active' : fields[5] as String,
    );
  }

  @override
  void write(BinaryWriter writer, CouponCode obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(obj.code)
      ..writeByte(1)
      ..write(obj.batchId)
      ..writeByte(2)
      ..write(obj.discountPercent)
      ..writeByte(3)
      ..write(obj.createdAt)
      ..writeByte(4)
      ..write(obj.expiresOn)
      ..writeByte(5)
      ..write(obj.status);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CouponCodeAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
