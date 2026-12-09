// Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
// SPDX-License-Identifier: BSD-3-Clause

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <exception>
#include <filesystem>
#include <fstream>
#include <future>
#include <iostream>
#include <map>
#include <memory>
#include <mutex>
#include <numeric>
#include <regex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#define CHECK(cond)                                                          \
	do {                                                                 \
		if (!(cond)) {                                               \
			std::cout << "FAIL " << __LINE__ << ": " #cond       \
				  << std::endl;                              \
			std::exit(1);                                        \
		}                                                            \
	} while (0)

namespace {

// QEMU has no directory semihosting and reports the host's ENOSYS.
constexpr int host_enosys = 38;

int destroyed;

struct Tracked {
	~Tracked() { destroyed++; }
};

struct Global {
	std::string name = "constructed";
} global;

struct Base {
	virtual ~Base() = default;
};

struct Derived : Base {};

thread_local int tls_value = 5;

std::atomic<int> tls_destroyed;

struct TlsTracked {
	int value = 3;
	~TlsTracked() { tls_destroyed++; }
};

thread_local TlsTracked tls_tracked;

[[gnu::noinline]] void thrower(int depth)
{
	Tracked tracked;

	if (depth == 0)
		throw std::out_of_range("deep");
	thrower(depth - 1);
}

void test_exceptions()
{
	try {
		thrower(3);
		CHECK(false);
	} catch (const std::logic_error &e) {
		CHECK(std::string(e.what()) == "deep");
	}
	CHECK(destroyed == 4);

	std::exception_ptr saved;
	std::thread([&] {
		try {
			throw std::runtime_error("from thread");
		} catch (...) {
			saved = std::current_exception();
		}
	}).join();
	try {
		std::rethrow_exception(saved);
	} catch (const std::runtime_error &e) {
		CHECK(std::string(e.what()) == "from thread");
	}
}

// Concurrent unwinding contends for libunwind's reader/writer lock.
void test_concurrent_exceptions()
{
	std::atomic<int> caught{0};
	std::vector<std::thread> threads;

	for (int t = 0; t < 4; t++)
		threads.emplace_back([&] {
			CHECK(tls_tracked.value == 3);
			for (int i = 0; i < 100; i++) {
				try {
					throw i;
				} catch (int value) {
					caught += value == i;
				}
			}
		});
	for (auto &thread : threads)
		thread.join();
	CHECK(caught == 400);
	CHECK(tls_destroyed == 4);
}

void test_library()
{
	std::unique_ptr<Base> base = std::make_unique<Derived>();
	CHECK(dynamic_cast<Derived *>(base.get()));

	std::vector<int> v(100);
	std::iota(v.begin(), v.end(), 1);
	std::reverse(v.begin(), v.end());
	std::sort(v.begin(), v.end());
	CHECK(std::accumulate(v.begin(), v.end(), 0) == 5050);

	std::map<std::string, int> m{{"b", 2}, {"a", 1}};
	CHECK(m.begin()->first == "a");

	std::stringstream ss;
	ss << 42 << ' ' << 2.5;
	int i;
	double d;
	ss >> i >> d;
	CHECK(i == 42 && d == 2.5);

	std::smatch match;
	std::string text = "arch v68";
	CHECK(std::regex_search(text, match, std::regex("v([0-9]+)")));
	CHECK(match[1] == "68");

	std::wstring wide = L"wide";
	CHECK(wide.size() == 4);
}

void test_threads()
{
	std::mutex mutex;
	std::condition_variable cv;
	std::atomic<long long> atomic_total{0};
	std::once_flag once;
	int ready = 0, once_count = 0;
	std::vector<std::thread> threads;

	tls_value = 9;
	for (int t = 0; t < 4; t++)
		threads.emplace_back([&] {
			CHECK(tls_value == 5);
			std::call_once(once, [&] { once_count++; });
			for (int i = 0; i < 1000; i++)
				atomic_total += 1;
			static Global function_local;
			CHECK(function_local.name == "constructed");
			std::lock_guard<std::mutex> guard(mutex);
			ready++;
			cv.notify_one();
		});
	{
		std::unique_lock<std::mutex> guard(mutex);
		cv.wait(guard, [&] { return ready == 4; });
		CHECK(!cv.wait_for(guard, std::chrono::milliseconds(1),
				   [] { return false; }));
	}
	for (auto &thread : threads)
		thread.join();
	CHECK(atomic_total == 4000 && once_count == 1 && tls_value == 9);

	auto future = std::async(std::launch::async, [] { return 6 * 7; });
	CHECK(future.get() == 42);

	auto start = std::chrono::steady_clock::now();
	std::this_thread::sleep_for(std::chrono::milliseconds(1));
	CHECK(std::chrono::steady_clock::now() - start >=
	      std::chrono::milliseconds(1));
}

void test_files()
{
	namespace fs = std::filesystem;

	std::ofstream("h2-test.tmp") << "line\n";
	std::string line;
	std::ifstream in("h2-test.tmp");
	CHECK(std::getline(in, line) && line == "line");
	in.close();

	CHECK(fs::exists("h2-test.tmp"));
	CHECK(fs::file_size("h2-test.tmp") == 5);
	std::error_code error;
	fs::directory_iterator entries(".", error);
	if (!error) {
		bool found = false;
		for (const auto &entry : entries)
			found |= entry.path().filename() == "h2-test.tmp";
		CHECK(found);
	} else {
		CHECK(error.value() == host_enosys);
		std::cout << "SKIP directory listing" << std::endl;
	}
	CHECK(fs::remove("h2-test.tmp"));
	CHECK(!fs::exists("h2-test.tmp"));
}

} // namespace

int main()
{
	CHECK(global.name == "constructed");
	std::cout << "iostream " << 2.5 << std::endl;
	test_exceptions();
	test_concurrent_exceptions();
	test_library();
	test_threads();
	test_files();
	std::cout << "PASS hello++" << std::endl;
	return 0;
}
