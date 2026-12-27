#!/bin/bash
set -e
export PATH="/opt/arm-eabi-4.7/bin:$PATH"
export ARCH=arm
export CROSS_COMPILE=arm-eabi-

cd /opt/src/rtl88x2bu

# Patch Makefile for GCC 4.7 and Telechips 3.18.24-tcc ARM kernel
sed -i 's/ccflags-y += -Wextra/ccflags-y += -DCONFIG_LITTLE_ENDIAN -DCONFIG_IOCTL_CFG80211 -DRTW_USE_CFG80211_STA_EVENT/' Makefile
sed -i 's/ccflags-y += -Wno-cast-function-type/#ccflags-y += -Wno-cast-function-type/' Makefile
sed -i 's/ccflags-y += -Wno-stringop-overread/#ccflags-y += -Wno-stringop-overread/' Makefile
sed -i 's/CONFIG_MP_INCLUDED = y/CONFIG_MP_INCLUDED = n/' Makefile
sed -i 's/CONFIG_LOAD_PHY_PARA_FROM_FILE = y/CONFIG_LOAD_PHY_PARA_FROM_FILE = n/' Makefile
sed -i 's/CONFIG_PLATFORM_I386_PC = y/CONFIG_PLATFORM_I386_PC = n/' Makefile

python3 - <<'PATCH_DRIVER'
# 1. os_dep/linux/os_intfs.c
p_intfs = "os_dep/linux/os_intfs.c"
s = open(p_intfs, "r").read()
assert "char *ifname = \"wlan%d\";" in s, "ifname not found in os_intfs.c"
assert "int rtw_en_napi = 1;" in s, "rtw_en_napi not found in os_intfs.c"
s = s.replace("int rtw_en_napi = 1;", "int rtw_en_napi = 0;", 1)
assert "int rtw_en_gro = 1;" in s, "rtw_en_gro not found in os_intfs.c"
s = s.replace("int rtw_en_gro = 1;", "int rtw_en_gro = 0;", 1)

target_timer = """\t_cancel_timer_ex(&padapter->mlmepriv.assoc_timer);

\t_cancel_timer_ex(&padapter->mlmepriv.scan_to_timer);"""

replacement_timer = """\t_cancel_timer_ex(&padapter->mlmepriv.assoc_timer);

\t_cancel_timer_ex(&padapter->mlmepriv.scan_to_timer);
\t_cancel_timer_ex(&padapter->mlmeextpriv.survey_timer);
\t_cancel_timer_ex(&padapter->mlmeextpriv.link_timer);
#ifdef CONFIG_SWTIMER_BASED_TXBCN
\t_cancel_timer_ex(&adapter_to_dvobj(padapter)->txbcn_timer);
#endif"""

assert target_timer in s, "target_timer not found in os_intfs.c"
s = s.replace(target_timer, replacement_timer, 1)

target_close = """\tpadapter->net_closed = _TRUE;
\tpadapter->netif_up = _FALSE;
\tpmlmepriv->LinkDetectInfo.bBusyTraffic = _FALSE;"""

replacement_close = """\tpadapter->net_closed = _TRUE;
\tpadapter->netif_up = _FALSE;
\tpmlmepriv->LinkDetectInfo.bBusyTraffic = _FALSE;

\tif (rtw_is_surprise_removed(padapter) || rtw_is_drv_stopped(padapter) || adapter_to_dvobj(padapter)->processing_dev_remove == _TRUE) {
\t\tif (pnetdev)
\t\t\trtw_netif_stop_queue(pnetdev);
\t\tRTW_INFO("-871x_drv - drv_close (surprise removed)\\n");
\t\treturn 0;
\t}"""

assert target_close in s, "target_close not found in os_intfs.c"
s = s.replace(target_close, replacement_close, 1)

target_unload_ips = """\t\t/* check the status of IPS */
\t\tif (rtw_hal_check_ips_status(padapter) == _TRUE || pwrctl->rf_pwrstate == rf_off) {"""

replacement_unload_ips = """\t\t/* check the status of IPS */
\t\tif (!rtw_is_surprise_removed(padapter) && (rtw_hal_check_ips_status(padapter) == _TRUE || pwrctl->rf_pwrstate == rf_off)) {"""

assert target_unload_ips in s, "target_unload_ips not found in os_intfs.c"
s = s.replace(target_unload_ips, replacement_unload_ips, 1)

target_set_ndev = """\tSET_NETDEV_DEV(ndev, dvobj_to_dev(adapter_to_dvobj(adapter)));"""
replacement_set_ndev = """\t/* Do not bind netdev sysfs parent to usb_interface so hot-unplug can safely quiesce without kobject_del conflict */"""
assert target_set_ndev in s, "target_set_ndev not found in os_intfs.c"
s = s.replace(target_set_ndev, replacement_set_ndev, 1)

open(p_intfs, "w").write(s)
print("Successfully patched os_dep/linux/os_intfs.c")

# 2. os_dep/linux/usb_intf.c
p_usb = "os_dep/linux/usb_intf.c"
u = open(p_usb, "r").read()

target_drv_init = """\t/* step 0. */
\tprocess_spec_devid(pdid);"""

replacement_drv_init = """\t/* Block usbfs (usbdev_open) AOA Request 51/52/53 vendor control writes on Gen5W */
\tif (pusb_intf && interface_to_usbdev(pusb_intf))
\t\tinterface_to_usbdev(pusb_intf)->dev.devt |= 0x00080000U;

\t/* step 0. */
\tprocess_spec_devid(pdid);"""

assert target_drv_init in u, "target_drv_init not found in usb_intf.c"
u = u.replace(target_drv_init, replacement_drv_init, 1)

target_drv_init_exit = """free_dvobj:
\tif (status != _SUCCESS)
\t\tusb_dvobj_deinit(pusb_intf);
exit:
\treturn status == _SUCCESS ? 0 : -ENODEV;"""

replacement_drv_init_exit = """free_dvobj:
\tif (status != _SUCCESS)
\t\tusb_dvobj_deinit(pusb_intf);
exit:
\tif (status != _SUCCESS && pusb_intf && interface_to_usbdev(pusb_intf))
\t\tinterface_to_usbdev(pusb_intf)->dev.devt &= ~0x00080000U;
\treturn status == _SUCCESS ? 0 : -ENODEV;"""

assert target_drv_init_exit in u, "target_drv_init_exit not found in usb_intf.c"
u = u.replace(target_drv_init_exit, replacement_drv_init_exit, 1)

target_deinit = """\tif (check_fwstate(pmlmepriv, _FW_LINKED))
\t\trtw_disassoc_cmd(padapter, 0, RTW_CMDF_DIRECTLY);

#ifdef CONFIG_AP_MODE
\tif (MLME_IS_AP(padapter) || MLME_IS_MESH(padapter)) {
\t\tfree_mlme_ap_info(padapter);
\t\t#ifdef CONFIG_HOSTAPD_MLME
\t\thostapd_mode_unload(padapter);
\t\t#endif
\t}
#endif

\t/*rtw_cancel_all_timer(if1);*/

#ifdef CONFIG_WOWLAN
\tpwrctl->wowlan_mode = _FALSE;
#endif /* CONFIG_WOWLAN */

\trtw_dev_unload(padapter);"""

replacement_deinit = """\tif (!rtw_is_surprise_removed(padapter) && !MLME_IS_AP(padapter) && check_fwstate(pmlmepriv, _FW_LINKED))
\t\trtw_disassoc_cmd(padapter, 0, RTW_CMDF_DIRECTLY);

\t/*rtw_cancel_all_timer(if1);*/

#ifdef CONFIG_WOWLAN
\tpwrctl->wowlan_mode = _FALSE;
#endif /* CONFIG_WOWLAN */

\trtw_dev_unload(padapter);

#ifdef CONFIG_AP_MODE
\tif (MLME_IS_AP(padapter) || MLME_IS_MESH(padapter)) {
\t\tfree_mlme_ap_info(padapter);
\t\t#ifdef CONFIG_HOSTAPD_MLME
\t\thostapd_mode_unload(padapter);
\t\t#endif
\t}
#endif"""

assert target_deinit in u, "target_deinit not found in usb_intf.c"
u = u.replace(target_deinit, replacement_deinit, 1)

target_remove = """\tRTW_INFO("+rtw_dev_remove\\n");

\tdvobj->processing_dev_remove = _TRUE;

\t/* TODO: use rtw_os_ndevs_deinit instead at the first stage of driver\x27s dev deinit function */
\trtw_os_ndevs_unregister(dvobj);

\tif (usb_drv.drv_registered == _TRUE) {
\t\t/* RTW_INFO("r871xu_dev_remove():padapter->bSurpriseRemoved == _TRUE\\n"); */
\t\trtw_set_surprise_removed(padapter);
\t}
\t/*else
\t{

\t\trtw_set_hw_init_completed(padapter, _FALSE);
\t}*/


#if defined(CONFIG_HAS_EARLYSUSPEND) || defined(CONFIG_ANDROID_POWER)
\trtw_unregister_early_suspend(pwrctl);
#endif

\tif (GET_HAL_DATA(padapter)->bFWReady == _TRUE) {
\t\trtw_pm_set_ips(padapter, IPS_NONE);
\t\trtw_pm_set_lps(padapter, PS_MODE_ACTIVE);

\t\tLeaveAllPowerSaveMode(padapter);
\t}
\trtw_set_drv_stopped(padapter);\t/*for stop thread*/"""

# Unregister tether even on physical disconnect so the name is free for the next plug.
replacement_remove = """\tRTW_INFO("+rtw_dev_remove\\n");

\tif (pusb_intf && interface_to_usbdev(pusb_intf))
\t\tinterface_to_usbdev(pusb_intf)->dev.devt &= ~0x00080000U;

\tif (!dvobj || !padapter)
\t\treturn;

\tdvobj->processing_dev_remove = _TRUE;

\tif (usb_drv.drv_registered == _TRUE)
\t\trtw_set_surprise_removed(padapter);

\trtw_set_drv_stopped(padapter);
\trtw_intf_stop(padapter);
\trtw_os_ndevs_unregister(dvobj);

#if defined(CONFIG_HAS_EARLYSUSPEND) || defined(CONFIG_ANDROID_POWER)
\trtw_unregister_early_suspend(pwrctl);
#endif

\tif (!rtw_is_surprise_removed(padapter) && GET_HAL_DATA(padapter)->bFWReady == _TRUE) {
\t\trtw_pm_set_ips(padapter, IPS_NONE);
\t\trtw_pm_set_lps(padapter, PS_MODE_ACTIVE);

\t\tLeaveAllPowerSaveMode(padapter);
\t}"""

assert target_remove in u, "target_remove not found in usb_intf.c"
u = u.replace(target_remove, replacement_remove, 1)

target_btcoex = """\trtw_btcoex_HaltNotify(padapter);"""
replacement_btcoex = """\tif (!rtw_is_surprise_removed(padapter))
\t\trtw_btcoex_HaltNotify(padapter);"""
assert target_btcoex in u, "target_btcoex not found in usb_intf.c"
u = u.replace(target_btcoex, replacement_btcoex, 1)

open(p_usb, "w").write(u)
print("Successfully patched os_dep/linux/usb_intf.c")

# 3. os_dep/linux/usb_ops_linux.c (prevent tasklet reschedule during surprise remove + guard usbctrl_vendorreq)
p_usb_ops = "os_dep/linux/usb_ops_linux.c"
uo = open(p_usb_ops, "r").read()

target_vreq = """\tif (RTW_CANNOT_IO(padapter)) {
\t\tstatus = -EPERM;
\t\tgoto exit;
\t}"""

replacement_vreq = """\tif (!udev || RTW_CANNOT_IO(padapter)) {
\t\tstatus = -EPERM;
\t\tgoto exit;
\t}"""

assert target_vreq in uo, "target_vreq not found in usb_ops_linux.c"
uo = uo.replace(target_vreq, replacement_vreq, 1)

target_write_complete = """\t/* if(rtw_txframes_pending(padapter))\t */
\t{
\t\ttasklet_hi_schedule(&pxmitpriv->xmit_tasklet);
\t}"""

replacement_write_complete = """\tif (!RTW_CANNOT_TX(padapter)) {
\t\ttasklet_hi_schedule(&pxmitpriv->xmit_tasklet);
\t}"""

assert target_write_complete in uo, "target_write_complete not found in usb_ops_linux.c"
uo = uo.replace(target_write_complete, replacement_write_complete, 1)

open(p_usb_ops, "w").write(uo)
print("Successfully patched os_dep/linux/usb_ops_linux.c")

# 3b. hal/rtl8822b/usb/rtl8822bu_halinit.c (propagate rtl8822b_init failure instead of returning _SUCCESS)
p_hal = "hal/rtl8822b/usb/rtl8822bu_halinit.c"
hl = open(p_hal, "r").read()

target_halinit = """\trtl8822b_init(padapter);

\thal_init_misc(padapter);"""

replacement_halinit = """\tstatus = rtl8822b_init(padapter);
\tif (status == _FAIL)
\t\treturn _FAIL;

\thal_init_misc(padapter);"""

assert target_halinit in hl, "target_halinit not found in rtl8822bu_halinit.c"
hl = hl.replace(target_halinit, replacement_halinit, 1)
open(p_hal, "w").write(hl)
print("Successfully patched hal/rtl8822b/usb/rtl8822bu_halinit.c")

# 4. os_dep/linux/ioctl_cfg80211.c (patch BOTH cfg80211_rtw_del_beacon and cfg80211_rtw_stop_ap, plus cfg80211_rtw_del_station + set_wiphy_dev)
p_cfg = "os_dep/linux/ioctl_cfg80211.c"
c = open(p_cfg, "r").read()

target_wiphy_dev = """\tset_wiphy_dev(wiphy, dev);"""
replacement_wiphy_dev = """\t/* Do not bind wiphy sysfs parent to usb_interface so hot-unplug can safely quiesce */"""
assert target_wiphy_dev in c, "target_wiphy_dev not found in ioctl_cfg80211.c"
c = c.replace(target_wiphy_dev, replacement_wiphy_dev, 1)

target_stop_ap = """\t_adapter *adapter = (_adapter *)rtw_netdev_priv(ndev);

\tRTW_INFO(FUNC_NDEV_FMT"\\n", FUNC_NDEV_ARG(ndev));

\trtw_stop_ap_cmd(adapter, RTW_CMDF_WAIT_ACK);"""

replacement_stop_ap = """\t_adapter *adapter = (_adapter *)rtw_netdev_priv(ndev);

\tRTW_INFO(FUNC_NDEV_FMT"\\n", FUNC_NDEV_ARG(ndev));

\tif (rtw_is_surprise_removed(adapter) || rtw_is_drv_stopped(adapter) || adapter_to_dvobj(adapter)->processing_dev_remove == _TRUE)
\t\treturn 0;

\trtw_stop_ap_cmd(adapter, RTW_CMDF_WAIT_ACK);"""

assert c.count(target_stop_ap) == 2, f"Expected 2 occurrences of target_stop_ap in ioctl_cfg80211.c, got {c.count(target_stop_ap)}"
c = c.replace(target_stop_ap, replacement_stop_ap)

target_del_sta = """\tRTW_INFO("+"FUNC_NDEV_FMT" mac=%pM\\n", FUNC_NDEV_ARG(ndev), target_mac);

\tif (check_fwstate(pmlmepriv, (_FW_LINKED | WIFI_AP_STATE | WIFI_MESH_STATE)) != _TRUE) {"""

replacement_del_sta = """\tRTW_INFO("+"FUNC_NDEV_FMT" mac=%pM\\n", FUNC_NDEV_ARG(ndev), target_mac);

\tif (rtw_is_surprise_removed(padapter) || rtw_is_drv_stopped(padapter) || adapter_to_dvobj(padapter)->processing_dev_remove == _TRUE)
\t\treturn 0;

\tif (check_fwstate(pmlmepriv, (_FW_LINKED | WIFI_AP_STATE | WIFI_MESH_STATE)) != _TRUE) {"""

assert target_del_sta in c, "target_del_sta not found in ioctl_cfg80211.c"
c = c.replace(target_del_sta, replacement_del_sta, 1)

open(p_cfg, "w").write(c)
print("Successfully patched os_dep/linux/ioctl_cfg80211.c")

# 5. core/rtw_cmd.c (guard rtw_cmd_filter and rtw_stop_ap_cmd during surprise remove)
p_cmd = "core/rtw_cmd.c"
cm = open(p_cmd, "r").read()

target_cmd_filter = """\tif ((!rtw_is_hw_init_completed(pcmdpriv->padapter) && (bAllow == _FALSE))
\t    || ATOMIC_READ(&(pcmdpriv->cmdthd_running)) == _FALSE\t/* com_thread not running */
\t   ) {"""

replacement_cmd_filter = """\tif ((!rtw_is_hw_init_completed(pcmdpriv->padapter) && (bAllow == _FALSE))
\t    || ATOMIC_READ(&(pcmdpriv->cmdthd_running)) == _FALSE\t/* com_thread not running */
\t    || rtw_is_surprise_removed(pcmdpriv->padapter)
\t    || rtw_is_drv_stopped(pcmdpriv->padapter)
\t   ) {"""

assert target_cmd_filter in cm, "target_cmd_filter not found in rtw_cmd.c"
cm = cm.replace(target_cmd_filter, replacement_cmd_filter, 1)

target_stop_ap_cmd = """u8 rtw_stop_ap_cmd(_adapter  *adapter, u8 flags)
{
#ifdef CONFIG_AP_MODE
\tstruct cmd_obj *cmdobj;
\tstruct drvextra_cmd_parm *parm;
\tstruct cmd_priv *pcmdpriv = &adapter->cmdpriv;
\tstruct submit_ctx sctx;
\tu8 res = _SUCCESS;"""

replacement_stop_ap_cmd = """u8 rtw_stop_ap_cmd(_adapter  *adapter, u8 flags)
{
#ifdef CONFIG_AP_MODE
\tstruct cmd_obj *cmdobj;
\tstruct drvextra_cmd_parm *parm;
\tstruct cmd_priv *pcmdpriv = &adapter->cmdpriv;
\tstruct submit_ctx sctx;
\tu8 res = _SUCCESS;

\tif (rtw_is_surprise_removed(adapter) || rtw_is_drv_stopped(adapter) || adapter_to_dvobj(adapter)->processing_dev_remove == _TRUE)
\t\treturn _SUCCESS;"""

assert target_stop_ap_cmd in cm, "target_stop_ap_cmd not found in rtw_cmd.c"
cm = cm.replace(target_stop_ap_cmd, replacement_stop_ap_cmd, 1)

open(p_cmd, "w").write(cm)
print("Successfully patched core/rtw_cmd.c")

# 6. core/rtw_ap.c
p_ap = "core/rtw_ap.c"
a = open(p_ap, "r").read()

target_sta_flush = """\tif (!MLME_IS_AP(padapter) && !MLME_IS_MESH(padapter))
\t\treturn ret;

\tRTW_INFO(FUNC_NDEV_FMT"\\n", FUNC_NDEV_ARG(padapter->pnetdev));"""

replacement_sta_flush = """\tif (!MLME_IS_AP(padapter) && !MLME_IS_MESH(padapter))
\t\treturn ret;

\tRTW_INFO(FUNC_NDEV_FMT"\\n", FUNC_NDEV_ARG(padapter->pnetdev));

\tif (rtw_is_surprise_removed(padapter) || rtw_is_drv_stopped(padapter) || adapter_to_dvobj(padapter)->processing_dev_remove == _TRUE) {
\t\t_enter_critical_bh(&pstapriv->asoc_list_lock, &irqL);
\t\tphead = &pstapriv->asoc_list;
\t\tplist = get_next(phead);
\t\twhile ((rtw_end_of_queue_search(phead, plist)) == _FALSE) {
\t\t\tpsta = LIST_CONTAINOR(plist, struct sta_info, asoc_list);
\t\t\tplist = get_next(plist);
\t\t\trtw_list_delete(&psta->asoc_list);
\t\t\tpstapriv->asoc_list_cnt--;
\t\t}
\t\t_exit_critical_bh(&pstapriv->asoc_list_lock, &irqL);
\t\treturn ret;
\t}"""

assert target_sta_flush in a, "target_sta_flush not found in rtw_ap.c"
a = a.replace(target_sta_flush, replacement_sta_flush, 1)

target_stop_ap_mode = """\trtw_sta_flush(padapter, _TRUE);
\trtw_ap_bcmc_sta_flush(padapter);

\t/* free_assoc_sta_resources\t */
\trtw_free_all_stainfo(padapter);

\tpsta = rtw_get_bcmc_stainfo(padapter);
\tif (psta) {
\t\trtw_sta_mstatus_disc_rpt(padapter, psta->cmn.mac_id);
\t\t/* _enter_critical_bh(&(pstapriv->sta_hash_lock), &irqL);\t\t */
\t\trtw_free_stainfo(padapter, psta);
\t\t/*_exit_critical_bh(&(pstapriv->sta_hash_lock), &irqL);*/
\t}"""

replacement_stop_ap_mode = """\trtw_sta_flush(padapter, _TRUE);
\tif (!rtw_is_surprise_removed(padapter) && !rtw_is_drv_stopped(padapter) && adapter_to_dvobj(padapter)->processing_dev_remove == _FALSE)
\t\trtw_ap_bcmc_sta_flush(padapter);

\t/* free_assoc_sta_resources\t */
\trtw_free_all_stainfo(padapter);

\tpsta = rtw_get_bcmc_stainfo(padapter);
\tif (psta) {
\t\tif (!rtw_is_surprise_removed(padapter) && !rtw_is_drv_stopped(padapter) && adapter_to_dvobj(padapter)->processing_dev_remove == _FALSE)
\t\t\trtw_sta_mstatus_disc_rpt(padapter, psta->cmn.mac_id);
\t\t/* _enter_critical_bh(&(pstapriv->sta_hash_lock), &irqL);\t\t */
\t\trtw_free_stainfo(padapter, psta);
\t\t/*_exit_critical_bh(&(pstapriv->sta_hash_lock), &irqL);*/
\t}"""

assert target_stop_ap_mode in a, "target_stop_ap_mode not found in rtw_ap.c"
a = a.replace(target_stop_ap_mode, replacement_stop_ap_mode, 1)

target_stop_ap_tail = """\tpmlmeext->bstart_bss = _FALSE;

\trtw_hal_rcr_set_chk_bssid(padapter, self_action);"""

replacement_stop_ap_tail = """\tpmlmeext->bstart_bss = _FALSE;

\tif (rtw_is_surprise_removed(padapter) || rtw_is_drv_stopped(padapter) || adapter_to_dvobj(padapter)->processing_dev_remove == _TRUE)
\t\treturn;

\trtw_hal_rcr_set_chk_bssid(padapter, self_action);"""

assert target_stop_ap_tail in a, "target_stop_ap_tail not found in rtw_ap.c"
a = a.replace(target_stop_ap_tail, replacement_stop_ap_tail, 1)

open(p_ap, "w").write(a)
print("Successfully patched core/rtw_ap.c")

# 7. core/rtw_sta_mgt.c (cancel any initialized tx_q_work before freeing pallocated_stainfo_buf)
p_sta = "core/rtw_sta_mgt.c"
st = open(p_sta, "r").read()

target_free_sta_priv = """\t\t/*===============================*/

\t\trtw_mfree_sta_priv_lock(pstapriv);"""

replacement_free_sta_priv = """\t\t/*===============================*/
\t\tif (pstapriv->pstainfo_buf) {
\t\t\tfor (index = 0; index < NUM_STA; index++) {
\t\t\t\tpsta = (struct sta_info *)(pstapriv->pstainfo_buf + index * sizeof(struct sta_info));
\t\t\t\tif (psta->tx_q_work.func)
\t\t\t\t\t_cancel_workitem_sync(&psta->tx_q_work);
\t\t\t}
\t\t}

\t\trtw_mfree_sta_priv_lock(pstapriv);"""

assert target_free_sta_priv in st, "target_free_sta_priv not found in rtw_sta_mgt.c"
st = st.replace(target_free_sta_priv, replacement_free_sta_priv, 1)

open(p_sta, "w").write(st)
print("Successfully patched core/rtw_sta_mgt.c")

# 8. Guard transmit queues during USB disconnect.
p_xmit = "os_dep/linux/xmit_linux.c"
x = open(p_xmit, "r").read()

target_wake_q = """static inline bool rtw_os_need_wake_queue(_adapter *padapter, u16 qidx)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 35))
\tstruct xmit_priv *pxmitpriv = &padapter->xmitpriv;"""

replacement_wake_q = """static inline bool rtw_os_need_wake_queue(_adapter *padapter, u16 qidx)
{
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(2, 6, 35))
\tstruct xmit_priv *pxmitpriv = &padapter->xmitpriv;

\tif (!padapter || !padapter->pnetdev || padapter->ndev_unregistering || padapter->net_closed || rtw_is_surprise_removed(padapter) || rtw_is_drv_stopped(padapter) || adapter_to_dvobj(padapter)->processing_dev_remove == _TRUE)
\t\treturn _FALSE;"""

assert target_wake_q in x, "target_wake_q not found in xmit_linux.c"
x = x.replace(target_wake_q, replacement_wake_q, 1)

target_xmit_sched = """\t_irqL  irqL;
\tstruct xmit_priv *pxmitpriv;

\tif (!padapter)
\t\treturn;"""

replacement_xmit_sched = """\t_irqL  irqL;
\tstruct xmit_priv *pxmitpriv;

\tif (!padapter || rtw_is_surprise_removed(padapter) || rtw_is_drv_stopped(padapter) || adapter_to_dvobj(padapter)->processing_dev_remove == _TRUE)
\t\treturn;"""

assert target_xmit_sched in x, "target_xmit_sched not found in xmit_linux.c"
x = x.replace(target_xmit_sched, replacement_xmit_sched, 1)

open(p_xmit, "w").write(x)
print("Successfully patched os_dep/linux/xmit_linux.c")
PATCH_DRIVER

prepare_kernel() {
    local cfg_file="$1"
    local nr_irqs="$2"
    cd /opt/src/linux-3.18.24
    cp "$cfg_file" .config.orig
    cp .config.orig .config
    yes "" | make ARCH=arm CROSS_COMPILE=arm-eabi- LOCALVERSION=-tcc oldconfig >/dev/null || true
    make ARCH=arm CROSS_COMPILE=arm-eabi- LOCALVERSION=-tcc modules_prepare

    python3 -c '
orig_lines = open(".config.orig").read().splitlines()
autoconf = ["/* Automatically generated from vehicle kernel config */\n"]
autoconf_mk = []
for line in orig_lines:
    line_s = line.strip()
    if line_s.startswith("CONFIG_") and "=" in line_s:
        k, v = line_s.split("=", 1)
        if k in ("CONFIG_NEED_MACH_IO_H", "CONFIG_WAKELOCK"):
            continue
        autoconf_mk.append(f"{k}={v}\n")
        if v == "y":
            autoconf.append(f"#define {k} 1\n")
        elif v == "m":
            autoconf.append(f"#define {k}_MODULE 1\n")
        else:
            autoconf.append(f"#define {k} {v}\n")
open(".config", "w").writelines(autoconf_mk)
open("include/config/auto.conf", "w").writelines(autoconf_mk)
open("include/generated/autoconf.h", "w").writelines(autoconf)
'
    echo "3.18.24-tcc" > include/config/kernel.release
    cat << 'EOF' > include/generated/utsrelease.h
#define UTS_RELEASE "3.18.24-tcc"
EOF
    mkdir -p include/mach
    cat << EOF > include/mach/irqs.h
#ifndef __ASM_ARCH_IRQS_H
#define __ASM_ARCH_IRQS_H
#define NR_IRQS $nr_irqs
#endif
EOF
    sleep 1
    touch include/config/auto.conf.cmd
    sleep 1
    touch include/config/auto.conf include/generated/autoconf.h include/config/kernel.release include/generated/utsrelease.h

    rm -f include/generated/bounds.h include/generated/asm-offsets.h arch/arm/kernel/asm-offsets.s kernel/bounds.s
    make ARCH=arm CROSS_COMPILE=arm-eabi- LOCALVERSION=-tcc prepare0

    sleep 1
    echo "3.18.24-tcc" > include/config/kernel.release
    cat << 'EOF' > include/generated/utsrelease.h
#define UTS_RELEASE "3.18.24-tcc"
EOF
    touch include/config/auto.conf include/generated/autoconf.h include/config/kernel.release include/generated/utsrelease.h
}

source /project/native_wifi/modules.sh
