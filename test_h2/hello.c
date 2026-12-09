// Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
// SPDX-License-Identifier: BSD-3-Clause

#include <dirent.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define CHECK(cond)                                                          \
	do {                                                                 \
		if (!(cond)) {                                               \
			printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
			exit(1);                                             \
		}                                                            \
	} while (0)

/* QEMU has no directory semihosting and reports the host's ENOSYS. */
#define HOST_ENOSYS 38

#define NTHREADS 4
#define NLOOPS 1000

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static int total;
static __thread int tls_value = 42;
static __thread int tls_zero;
static int ctor_ran;

__attribute__((constructor)) static void ctor(void)
{
	ctor_ran = 1;
}

static void *worker(void *arg)
{
	int id = (int)(long)arg;

	CHECK(tls_value == 42 && tls_zero == 0);
	tls_value = id;
	for (int i = 0; i < NLOOPS; i++) {
		void *p = malloc(16 + id);

		CHECK(p);
		free(p);
		pthread_mutex_lock(&lock);
		total++;
		pthread_mutex_unlock(&lock);
	}
	printf("thread %d done\n", id);
	CHECK(tls_value == id);
	return arg;
}

static void test_threads(void)
{
	pthread_t threads[NTHREADS];

	tls_value = 7;
	for (long i = 0; i < NTHREADS; i++)
		CHECK(pthread_create(&threads[i], NULL, worker, (void *)i) == 0);
	for (long i = 0; i < NTHREADS; i++) {
		void *ret;

		CHECK(pthread_join(threads[i], &ret) == 0);
		CHECK(ret == (void *)i);
	}
	CHECK(total == NTHREADS * NLOOPS);
	CHECK(tls_value == 7);
}

static void test_files(void)
{
	char buf[32];
	struct stat st;
	struct dirent *entry;
	int found = 0;
	FILE *f;
	DIR *dir;

	f = fopen("h2-test.tmp", "w");
	CHECK(f);
	CHECK(fprintf(f, "value %d\n", 1234) > 0);
	CHECK(fclose(f) == 0);

	f = fopen("h2-test.tmp", "r");
	CHECK(f);
	CHECK(fgets(buf, sizeof(buf), f));
	CHECK(strcmp(buf, "value 1234\n") == 0);
	CHECK(fseek(f, 6, SEEK_SET) == 0);
	CHECK(fgetc(f) == '1');
	CHECK(fclose(f) == 0);

	CHECK(stat("h2-test.tmp", &st) == 0 && st.st_size == 11);

	dir = opendir(".");
	if (dir) {
		while ((entry = readdir(dir)))
			found |= strcmp(entry->d_name, "h2-test.tmp") == 0;
		CHECK(closedir(dir) == 0);
		CHECK(found);
	} else {
		CHECK(errno == HOST_ENOSYS);
		printf("SKIP directory listing\n");
	}

	CHECK(unlink("h2-test.tmp") == 0);
	errno = 0;
	CHECK(fopen("h2-test.tmp", "r") == NULL && errno == ENOENT);
}

static void test_time(void)
{
	struct timespec before, after, nap = { .tv_nsec = 1000000 };

	CHECK(clock_gettime(CLOCK_MONOTONIC, &before) == 0);
	CHECK(nanosleep(&nap, NULL) == 0);
	CHECK(clock_gettime(CLOCK_MONOTONIC, &after) == 0);
	CHECK(after.tv_sec > before.tv_sec || after.tv_nsec > before.tv_nsec);
}

int main(int argc, char **argv)
{
	CHECK(ctor_ran);
	CHECK(argc == 3);
	CHECK(strcmp(argv[1], "one") == 0 && strcmp(argv[2], "two") == 0);
	printf("float %.3f int64 %lld\n", 3.14159, 1LL << 40);
	test_threads();
	test_files();
	test_time();
	printf("PASS hello\n");
	return 0;
}
