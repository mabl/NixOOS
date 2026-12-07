/* SPDX-License-Identifier: GPL-2.0+ */
/*
 * Board header of the Rigol MHO900 full card, installed as include/configs/evb_rk3399.h: the build is on
 * TARGET_EVB_RK3399 (SYS_CONFIG_NAME has no prompt on ARM, so the target's header is the board's), and this is that
 * header without its console variables (ROCKCHIP_DEVICE_SETTINGS), which the board's environment file owns
 * (mho900.env, ram-boot.env): with the header's stdin in CFG_EXTRA_ENV_SETTINGS the file could not keep a USB keyboard
 * out of the RAM-only U-Boot.
 */

#ifndef __RIGOL_MHO900_H
#define __RIGOL_MHO900_H

#include <configs/rk3399_common.h>

#endif
