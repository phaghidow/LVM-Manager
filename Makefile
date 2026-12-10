CC := gcc
CPPFLAGS := -Iinclude -D_POSIX_C_SOURCE=200809L
CFLAGS := -std=c11 -Wall -Wextra -Wpedantic -O2
LDLIBS := -pthread -lm
SOURCES := src/main.c src/config.c src/poisson.c src/history.c src/creator.c src/deleter.c
OBJECTS := $(SOURCES:src/%.c=build/%.o)
.PHONY: all clean
all: build/lvm-manager
build/lvm-manager: $(OBJECTS)
	$(CC) -o $@ $^ $(LDLIBS)
build/%.o: src/%.c | build
	$(CC) $(CPPFLAGS) $(CFLAGS) -c $< -o $@
build:
	mkdir -p build
clean:
	rm -rf build
