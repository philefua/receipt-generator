// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'coupon_batch.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class CouponBatchAdapter extends TypeAdapter<CouponBatch> {
  @override
  final int typeId = 16;

  @override
  CouponBatch read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return CouponBatch(
      batchId: fields[0] as String,
      quantity: fields[1] as int,
      discountPercent: fields[2] as double,
      createdAt: fields[3] as DateTime,
      validityDays: fields[4] as int,
    );
  }

  @override
  void write(BinaryWriter writer, CouponBatch obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.batchId)
      ..writeByte(1)
      ..write(obj.quantity)
      ..writeByte(2)
      ..write(obj.discountPercent)
      ..writeByte(3)
      ..write(obj.createdAt)
      ..writeByte(4)
      ..write(obj.validityDays);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CouponBatchAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
