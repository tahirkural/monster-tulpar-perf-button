obj-m += tulpar_perf.o

KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean

load: all
	sudo rmmod tulpar_perf 2>/dev/null || true
	sudo insmod tulpar_perf.ko

unload:
	sudo rmmod tulpar_perf 2>/dev/null || true

.PHONY: all clean load unload
