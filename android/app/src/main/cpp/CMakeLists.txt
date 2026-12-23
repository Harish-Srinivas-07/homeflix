cmake_minimum_required(VERSION 3.22.1)
project(holepunch C)

add_library(holepunch SHARED holepunch.c)
# Android 15 devices with 16 KB pages.
target_link_options(holepunch PRIVATE "-Wl,-z,max-page-size=16384")
