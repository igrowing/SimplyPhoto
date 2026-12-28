cmake_minimum_required(VERSION 3.22.1)
project(simplyphoto_mpeg C)

add_library(simplyphoto_mpeg SHARED mpeg_video.c)
# Fast enough in debug builds too. Overflowing numbers of damaged files wrap around instead of being undefined.
target_compile_options(simplyphoto_mpeg PRIVATE -O2 -fwrapv -Wall -Wno-unused-const-variable)
target_link_libraries(simplyphoto_mpeg jnigraphics)
