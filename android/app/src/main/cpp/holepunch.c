#define _GNU_SOURCE

#include <fcntl.h>
#include <jni.h>
#include <linux/falloc.h>
#include <stdlib.h>
#include <unistd.h>

JNIEXPORT jboolean JNICALL
Java_com_harish_homeflix_HolePunch_nativePunch(
    JNIEnv *env, jobject self, jbyteArray path, jlong offset, jlong length) {
    if (offset < 0 || length <= 0) return JNI_FALSE;
    jsize size = (*env)->GetArrayLength(env, path);
    char *name = calloc((size_t)size + 1, 1);
    if (name == NULL) return JNI_FALSE;
    (*env)->GetByteArrayRegion(env, path, 0, size, (jbyte *)name);
    // Large-file calls, so files over 2 GB also work on 32-bit TVs.
    int fd = open(name, O_WRONLY | O_CLOEXEC | O_LARGEFILE);
    free(name);
    if (fd < 0) return JNI_FALSE;
    int result = fallocate64(fd, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, offset, length);
    close(fd);
    return result == 0 ? JNI_TRUE : JNI_FALSE;
}
