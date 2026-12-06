# Kbuild for the out-of-tree tm16xx display driver, used instead of the upstream repo's
# Makefile (which is a copy of the whole auxdisplay Makefile and tries to build drivers
# whose sources it doesn't ship). line-display comes from the kernel itself (CONFIG_LINEDISP).
obj-m += tm16xx.o tm16xx_i2c.o tm16xx_spi.o
tm16xx-y += tm16xx_core.o tm16xx_keypad.o
ccflags-y += -DCONFIG_TM16XX -DCONFIG_TM16XX_KEYPAD -DCONFIG_TM16XX_I2C -DCONFIG_TM16XX_SPI
ccflags-y += -include $(src)/tm16xx_compat.h -I$(src)/../../include/
