/* What Kotlin's `Records` (Records.kt) calls: whole rows, since each call from Kotlin to C costs time.
**
** A row is a Java array. NULL is null, an integer a Long, a real a Double, a text a sqlite4.Text and a blob a byte[].
*/
#include <jni.h>
#include <stdlib.h>
#include "sqlite4.h"

static struct {
  jclass object, long_, double_, text, bytes;
  jmethodID new_long, new_double, new_text, long_value, double_value;
  jfieldID text_bytes;
} java;

static jclass class_of(JNIEnv *env, const char *name) {
  jclass found = (*env)->FindClass(env, name);
  return found ? (*env)->NewGlobalRef(env, found) : NULL;
}

JNIEXPORT jint JNI_OnLoad(JavaVM *machine, void *unused) {
  JNIEnv *env;
  if ((*machine)->GetEnv(machine, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  java.object = class_of(env, "java/lang/Object");
  java.long_ = class_of(env, "java/lang/Long");
  java.double_ = class_of(env, "java/lang/Double");
  java.text = class_of(env, "sqlite4/Text");
  java.bytes = class_of(env, "[B");
  if (!java.object || !java.long_ || !java.double_ || !java.text || !java.bytes) return JNI_ERR;
  java.new_long = (*env)->GetStaticMethodID(env, java.long_, "valueOf", "(J)Ljava/lang/Long;");
  java.new_double = (*env)->GetStaticMethodID(env, java.double_, "valueOf", "(D)Ljava/lang/Double;");
  java.new_text = (*env)->GetMethodID(env, java.text, "<init>", "([B)V");
  java.long_value = (*env)->GetMethodID(env, java.long_, "longValue", "()J");
  java.double_value = (*env)->GetMethodID(env, java.double_, "doubleValue", "()D");
  java.text_bytes = (*env)->GetFieldID(env, java.text, "bytes", "[B");
  return (*env)->ExceptionCheck(env) ? JNI_ERR : JNI_VERSION_1_6;
}

static void raise(JNIEnv *env, const char *kind, const char *why) {
  jclass found = (*env)->FindClass(env, kind);
  if (found) (*env)->ThrowNew(env, found, why);
}

/* The library wants bytes that nobody changes meanwhile, and another thread could change a Java array. So it gets a copy,
** which the caller frees. If there is no room, this raises an error and gives NULL. */
static uint8_t *copy_of(JNIEnv *env, jbyteArray array, size_t *size) {
  jsize length = (*env)->GetArrayLength(env, array);
  uint8_t *copy = malloc((size_t)length + 1);
  *size = (size_t)length;
  if (copy) (*env)->GetByteArrayRegion(env, array, 0, length, (jbyte *)copy);
  else raise(env, "java/lang/OutOfMemoryError", "no room for a copy of some bytes");
  return copy;
}

static jbyteArray java_bytes(JNIEnv *env, const uint8_t *bytes, size_t size) {
  jbyteArray made = (*env)->NewByteArray(env, (jsize)size);
  if (made) (*env)->SetByteArrayRegion(env, made, 0, (jsize)size, (const jbyte *)bytes);
  return made;
}

/* ---- Integers */

/* Gives the integer's length, or 0, and puts the integer into value[0]. */
JNIEXPORT jint JNICALL Java_sqlite4_Records_readInteger(JNIEnv *env, jclass own, jbyteArray bytes, jint start, jlongArray value) {
  uint8_t some[9];
  jsize length = (*env)->GetArrayLength(env, bytes);
  if (start < 0 || start > length) {
    raise(env, "java/lang/IndexOutOfBoundsException", "`start` is outside of the bytes");
    return 0;
  }
  jsize size = length - start < 9 ? length - start : 9;
  uint64_t found = 0;
  (*env)->GetByteArrayRegion(env, bytes, start, size, (jbyte *)some);
  size_t used = sqlite4_varint_read(some, (size_t)size, &found);
  if (used > 0) (*env)->SetLongArrayRegion(env, value, 0, 1, (const jlong *)&found);
  return (jint)used;
}

JNIEXPORT jbyteArray JNICALL Java_sqlite4_Records_writeInteger(JNIEnv *env, jclass own, jlong value) {
  uint8_t some[9];
  return java_bytes(env, some, sqlite4_varint_write(some, sizeof some, (uint64_t)value));
}

/* ---- Rows */

static jobject java_value(JNIEnv *env, const sqlite4_row *row, size_t column) {
  size_t size;
  const uint8_t *bytes;
  switch (sqlite4_row_kind(row, column)) {
    case SQLITE4_INTEGER:
      return (*env)->CallStaticObjectMethod(env, java.long_, java.new_long, (jlong)sqlite4_row_integer(row, column));
    case SQLITE4_REAL:
      return (*env)->CallStaticObjectMethod(env, java.double_, java.new_double, sqlite4_row_real(row, column));
    case SQLITE4_TEXT: {
      bytes = sqlite4_row_bytes(row, column, &size);
      jbyteArray copy = java_bytes(env, bytes, size);
      jobject text = copy ? (*env)->NewObject(env, java.text, java.new_text, copy) : NULL;
      (*env)->DeleteLocalRef(env, copy);
      return text;
    }
    case SQLITE4_BLOB:
      bytes = sqlite4_row_bytes(row, column, &size);
      return java_bytes(env, bytes, size);
    default:
      return NULL;
  }
}

/* The first `wanted` columns of a record, or null if they are damaged. */
JNIEXPORT jobjectArray JNICALL Java_sqlite4_Records_readRow(JNIEnv *env, jclass own, jbyteArray record, jint wanted) {
  size_t size;
  uint8_t *bytes = copy_of(env, record, &size);
  jobjectArray values = NULL;
  if (bytes == NULL) return NULL;
  sqlite4_row *row = sqlite4_row_new();
  if (sqlite4_row_read(row, bytes, size, wanted < 0 ? 0 : (size_t)wanted)) {
    size_t columns = sqlite4_row_columns(row);
    values = (*env)->NewObjectArray(env, (jsize)columns, java.object, NULL);
    for (size_t i = 0; i < columns && !(*env)->ExceptionCheck(env); i++) {
      jobject value = java_value(env, row, i);
      if (value) (*env)->SetObjectArrayElement(env, values, (jsize)i, value);
      (*env)->DeleteLocalRef(env, value);
    }
  }
  sqlite4_row_free(row);
  free(bytes);
  return values;
}

/* Adds a Java value to a row. Gives the copy of a text or a blob, which the row borrows. */
static uint8_t *add_value(JNIEnv *env, sqlite4_row *row, jobject value) {
  if (value == NULL) {
    sqlite4_row_add_null(row);
  } else if ((*env)->IsInstanceOf(env, value, java.long_)) {
    sqlite4_row_add_integer(row, (*env)->CallLongMethod(env, value, java.long_value));
  } else if ((*env)->IsInstanceOf(env, value, java.double_)) {
    sqlite4_row_add_real(row, (*env)->CallDoubleMethod(env, value, java.double_value));
  } else if ((*env)->IsInstanceOf(env, value, java.text)) {
    size_t size;
    jbyteArray array = (*env)->GetObjectField(env, value, java.text_bytes);
    uint8_t *copy = copy_of(env, array, &size);
    (*env)->DeleteLocalRef(env, array);
    if (copy) sqlite4_row_add_text(row, copy, size);
    return copy;
  } else if ((*env)->IsInstanceOf(env, value, java.bytes)) {
    size_t size;
    uint8_t *copy = copy_of(env, value, &size);
    if (copy) sqlite4_row_add_blob(row, copy, size);
    return copy;
  } else {
    raise(env, "java/lang/IllegalArgumentException", "a column is null, a Long, a Double, a Text or a ByteArray");
  }
  return NULL;
}

/* The record of a row, or null if SQLite allows none. */
JNIEXPORT jbyteArray JNICALL Java_sqlite4_Records_writeRow(JNIEnv *env, jclass own, jobjectArray values) {
  jsize columns = (*env)->GetArrayLength(env, values);
  uint8_t **copies = calloc((size_t)columns + 1, sizeof *copies);
  jbyteArray record = NULL;
  if (copies == NULL) {
    raise(env, "java/lang/OutOfMemoryError", "no room for a row");
    return NULL;
  }
  sqlite4_row *row = sqlite4_row_new();
  for (jsize i = 0; i < columns && !(*env)->ExceptionCheck(env); i++) {
    jobject value = (*env)->GetObjectArrayElement(env, values, i);
    copies[i] = add_value(env, row, value);
    (*env)->DeleteLocalRef(env, value);
  }
  size_t size = (*env)->ExceptionCheck(env) ? 0 : sqlite4_row_size(row);
  if (size) {
    uint8_t *bytes = malloc(size);
    if (bytes) record = java_bytes(env, bytes, sqlite4_row_write(row, bytes, size));
    else raise(env, "java/lang/OutOfMemoryError", "no room for a record");
    free(bytes);
  }
  sqlite4_row_free(row);
  for (jsize i = 0; i < columns; i++) free(copies[i]);
  free(copies);
  return record;
}
