// Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
// SPDX-License-Identifier: BSD-3-Clause

#include <algorithm>
#include <array>
#include <atomic>
#include <expected>
#include <future>
#include <iostream>
#include <numeric>
#include <optional>
#include <ranges>
#include <span>
#include <stdexcept>
#include <string>
#include <string_view>
#include <type_traits>
#include <variant>
#include <vector>

namespace {

std::expected<int, std::string> parse_number(std::string_view text)
{
	if (text.empty())
		return std::unexpected("empty number");

	int value = 0;
	for (char character : text) {
		if (character < '0' || character > '9')
			return std::unexpected("not a decimal number");
		value = value * 10 + character - '0';
	}
	return value;
}

int sum(std::span<const int> values)
{
	return std::accumulate(values.begin(), values.end(), 0);
}

void require(bool condition, std::string_view message)
{
	if (!condition)
		throw std::runtime_error(std::string(message));
}

} // namespace

int main()
{
	try {
		std::vector<int> values{9, 1, 4, 1, 5, 9};
		std::ranges::sort(values);
		require(std::ranges::equal(values, std::array{1, 1, 4, 5, 9, 9}),
			"ranges sort");

		auto parsed = parse_number("42");
		require(parsed && *parsed == 42, "std::expected value");
		auto invalid = parse_number("4x");
		require(!invalid && invalid.error() == "not a decimal number",
			"std::expected error");

		std::variant<int, std::string> result = std::string("Hexagon");
		std::string greeting = std::visit(
			[](const auto &value) -> std::string {
				using value_type = std::decay_t<decltype(value)>;
				if constexpr (std::is_same_v<value_type, std::string>)
					return "Hello, " + value;
				else
					return "Answer: " + std::to_string(value);
			},
			result);
		require(greeting == "Hello, Hexagon", "std::variant");

		std::optional<int> first_even;
		for (int value : values) {
			if (value % 2 == 0) {
				first_even = value;
				break;
			}
		}
		require(first_even == 4, "std::optional");

		std::atomic<int> completed{0};
		auto worker = std::async(std::launch::async, [&] {
			completed.fetch_add(1, std::memory_order_relaxed);
			return sum(values);
		});
		require(worker.get() == 29 && completed == 1, "std::async");

		std::cout << "sorted sum: " << sum(values) << '\n';
		std::cout << "PASS h2_demo" << std::endl;
	} catch (const std::exception &error) {
		std::cout << "FAIL: " << error.what() << std::endl;
		return 1;
	}
}
