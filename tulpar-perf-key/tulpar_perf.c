// SPDX-License-Identifier: GPL-2.0-only
/*
 * tulpar_perf.c - Monster Tulpar T7 V20.2 Performance Button Driver
 *
 * Uses the Tongfang/Uniwill WMI method GUID ABBC0F6F-8EA1-11D1-00A0-C90629100000
 * (ACPI WMBC, method_id=4 -> OEMG -> RKBC) to monitor EC[0x0751] for the
 * 3 hardware performance modes on Monster Tulpar T7 V20.2:
 *   0xA0 -> Power Saver (Guc Tasarrufu / Ofis)
 *   0x20 -> Balanced (Orta / Dengeli)
 *   0x30 -> Performance (En Yuksek / Turbo)
 *
 * Emits a real Linux input key event (default: KEY_PROG1 = 148) on each press.
 */

#include <linux/acpi.h>
#include <linux/input.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/slab.h>
#include <linux/wmi.h>
#include <linux/workqueue.h>

#define DRIVER_NAME "tulpar_perf"
#define UNIWILL_WMI_WMBC_GUID "ABBC0F6F-8EA1-11D1-00A0-C90629100000"

#define WMBC_METHOD_OEMG	4
#define OEMG_CMD_READ_EC	0x00000100
#define UW_EC_REG_PERF_MODE	0x0751

#define TULPAR_MODE_POWER_SAVER	0xA0
#define TULPAR_MODE_BALANCED	0x20
#define TULPAR_MODE_PERFORMANCE	0x30

static unsigned int perf_keycode = KEY_PROG1;
module_param(perf_keycode, uint, 0644);
MODULE_PARM_DESC(perf_keycode, "Linux input keycode to emit (default: KEY_PROG1 = 148)");

static unsigned int poll_ms = 150;
module_param(poll_ms, uint, 0644);
MODULE_PARM_DESC(poll_ms, "EC mode register poll interval in ms (default: 150)");

static unsigned int current_mode_reg;
module_param(current_mode_reg, uint, 0444);
MODULE_PARM_DESC(current_mode_reg, "Current raw value of EC[0x0751] (0xa0=power-saver, 0x20=balanced, 0x30=performance)");

struct tulpar_wmi_priv {
	struct wmi_device *wdev;
	struct input_dev *idev;
	struct delayed_work poll_work;
	u8 last_0751;
	bool initialized;
};

static const char *tulpar_mode_name(u8 val)
{
	switch (val) {
	case TULPAR_MODE_POWER_SAVER:
		return "power-saver";
	case TULPAR_MODE_BALANCED:
		return "balanced";
	case TULPAR_MODE_PERFORMANCE:
		return "performance";
	default:
		return "unknown";
	}
}

static int tulpar_ec_read16(struct wmi_device *wdev, u16 addr, u8 *val_out)
{
	u8 in_buf[40] = { 0 };
	struct acpi_buffer input = { sizeof(in_buf), in_buf };
	struct acpi_buffer output = { ACPI_ALLOCATE_BUFFER, NULL };
	union acpi_object *obj;
	acpi_status status;
	int ret = -EIO;

	/* AC00 layout from DSDT: SA00=addr_lo, SA01=addr_hi, SAC1(offset 4)=0x0100 (RKBC) */
	in_buf[0] = addr & 0xFF;
	in_buf[1] = (addr >> 8) & 0xFF;
	in_buf[4] = OEMG_CMD_READ_EC & 0xFF;
	in_buf[5] = (OEMG_CMD_READ_EC >> 8) & 0xFF;

	status = wmidev_evaluate_method(wdev, 0, WMBC_METHOD_OEMG, &input, &output);
	if (ACPI_FAILURE(status))
		return -EIO;

	obj = output.pointer;
	if (!obj)
		return -EIO;

	if (obj->type == ACPI_TYPE_BUFFER && obj->buffer.length >= 1) {
		*val_out = obj->buffer.pointer[0];
		ret = 0;
	} else if (obj->type == ACPI_TYPE_INTEGER) {
		*val_out = (u8)(obj->integer.value & 0xFF);
		ret = 0;
	}

	kfree(obj);
	return ret;
}

static void tulpar_emit_key(struct input_dev *idev, unsigned int keycode)
{
	input_report_key(idev, keycode, 1);
	input_sync(idev);
	input_report_key(idev, keycode, 0);
	input_sync(idev);
}

static void tulpar_poll_fn(struct work_struct *work)
{
	struct tulpar_wmi_priv *priv =
		container_of(to_delayed_work(work), struct tulpar_wmi_priv, poll_work);
	u8 v751 = 0;

	if (tulpar_ec_read16(priv->wdev, UW_EC_REG_PERF_MODE, &v751) == 0) {
		if (!priv->initialized) {
			priv->last_0751 = v751;
			current_mode_reg = v751;
			priv->initialized = true;
			dev_info(&priv->wdev->dev,
				 "Ready | mode=%s (EC[0x0751]=0x%02x)\n",
				 tulpar_mode_name(v751), v751);
		} else if (v751 != priv->last_0751) {
			dev_info(&priv->wdev->dev,
				 "Performance button: %s (0x%02x) -> %s (0x%02x) | keycode=%u\n",
				 tulpar_mode_name(priv->last_0751), priv->last_0751,
				 tulpar_mode_name(v751), v751, perf_keycode);
			priv->last_0751 = v751;
			current_mode_reg = v751;
			tulpar_emit_key(priv->idev, perf_keycode);
		}
	}

	schedule_delayed_work(&priv->poll_work, msecs_to_jiffies(poll_ms));
}

static int tulpar_wmi_probe(struct wmi_device *wdev, const void *context)
{
	struct tulpar_wmi_priv *priv;
	struct input_dev *idev;
	int err;

	priv = devm_kzalloc(&wdev->dev, sizeof(*priv), GFP_KERNEL);
	if (!priv)
		return -ENOMEM;

	idev = devm_input_allocate_device(&wdev->dev);
	if (!idev)
		return -ENOMEM;

	idev->name = "Monster Tulpar T7 V20.2 Performance Key";
	idev->phys = "wmi/ABBC0F6F/input0";
	idev->id.bustype = BUS_HOST;
	idev->dev.parent = &wdev->dev;

	__set_bit(EV_KEY, idev->evbit);
	__set_bit(KEY_PROG1, idev->keybit);
	__set_bit(KEY_PROG2, idev->keybit);
	__set_bit(KEY_F13, idev->keybit);
	__set_bit(KEY_PERFORMANCE, idev->keybit);
	if (perf_keycode < KEY_MAX)
		__set_bit(perf_keycode, idev->keybit);

	err = input_register_device(idev);
	if (err)
		return err;

	priv->wdev = wdev;
	priv->idev = idev;
	INIT_DELAYED_WORK(&priv->poll_work, tulpar_poll_fn);
	dev_set_drvdata(&wdev->dev, priv);

	schedule_delayed_work(&priv->poll_work, msecs_to_jiffies(50));
	return 0;
}

static void tulpar_wmi_remove(struct wmi_device *wdev)
{
	struct tulpar_wmi_priv *priv = dev_get_drvdata(&wdev->dev);

	if (priv)
		cancel_delayed_work_sync(&priv->poll_work);
	dev_info(&wdev->dev, "Unloaded Monster Tulpar performance button driver\n");
}

static const struct wmi_device_id tulpar_wmi_id_table[] = {
	{ .guid_string = UNIWILL_WMI_WMBC_GUID },
	{ }
};
MODULE_DEVICE_TABLE(wmi, tulpar_wmi_id_table);

static struct wmi_driver tulpar_wmi_driver = {
	.driver = {
		.name = DRIVER_NAME,
	},
	.id_table = tulpar_wmi_id_table,
	.no_singleton = true,
	.probe = tulpar_wmi_probe,
	.remove = tulpar_wmi_remove,
};

module_wmi_driver(tulpar_wmi_driver);

MODULE_AUTHOR("Monster Tulpar T7 V20.2 Custom Driver");
MODULE_DESCRIPTION("Monster Tulpar T7 V20.2 Performance Button Driver (EC 0x0751 via WMBC)");
MODULE_LICENSE("GPL");
