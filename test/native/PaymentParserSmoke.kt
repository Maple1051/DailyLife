package com.dailylife.daily_life.payments

fun main() {
    // Synthetic values, including a fixture based on the observed Alipay format.
    val wechat = PaymentChannel.WECHAT
    val alipay = PaymentChannel.ALIPAY
    val receipt = PaymentParser.parse(wechat, listOf(
        "微信支付", "支付成功", "支付金额：¥0.01", "商户名称：示例店铺",
        "支付时间：2026-11-27 19:50:10", "交易号：TEST123456789",
    ))
    check(receipt?.cents == 1L && receipt.type == "待确认")
    check(receipt?.merchant == "示例店铺")
    check(receipt?.transactionTime == "2026-11-27 19:50:10")
    check(receipt?.transactionId == "TEST123456789")
    check(PaymentParser.parse(alipay, listOf("付款成功 ¥12.30"))?.cents == 1230L)
    check(PaymentParser.parse(alipay, listOf("账单支付成功，原价 ¥8.00，实付：6元"))?.cents == 600L)
    check(PaymentParser.parse(alipay, listOf("付款成功 ¥12.30 ¥2.00"))?.cents == null)
    check(PaymentParser.parse(alipay, listOf("付款成功"))?.issue != null)
    check(PaymentParser.parse(alipay, listOf("退款成功 12元"))?.type == "退款")
    check(PaymentParser.parse(alipay, listOf("转账成功 10元"))?.type == "转账")
    check(PaymentParser.parse(alipay, listOf("待付款，支付金额 ¥8")) == null)
    check(PaymentParser.parse(wechat, listOf("聊天好友", "支付成功 ¥9.99")) == null)
    val transferHint = PaymentParser.parse(wechat, listOf("示例好友：[转账] ¥19.99"))
    check(transferHint?.type == "转账" && transferHint.cents == null && transferHint.issue != null)
    val packetHint = PaymentParser.parse(wechat, listOf("[微信红包] 恭喜发财"))
    check(packetHint?.type == "红包" && packetHint.cents == null)
    val packetReceipt = PaymentParser.parse(wechat, listOf("微信支付", "红包领取成功", "领取金额：¥2.34"))
    check(packetReceipt?.type == "红包" && packetReceipt.cents == 234L)
    check(PaymentParser.parse(wechat, listOf("微信支付", "红包已领取，余额 ¥50.00"))?.cents == null)
    check(PaymentParser.parse(wechat, listOf("微信支付", "转账成功", "转账金额：¥3.45"))?.cents == 345L)
    check(PaymentParser.parse(alipay, listOf("[转账] ¥19.99")) == null)
    check(PaymentParser.parse(alipay, listOf("支付失败 ¥0.01")) == null)
    val debit = PaymentParser.parse(alipay, listOf("交易提醒", "你有一笔12.34元的支出，点击领取8个支付宝积分。可领取5元奖励。"))
    check(debit?.cents == 1234L && debit.type == "待确认")
    check(debit?.merchant == null && debit?.transactionTime == null && debit?.transactionId == null)
    check(PaymentParser.parse(alipay, listOf("交易提醒", "点击领取8个支付宝积分。")) == null)
    check(PaymentParser.parse(alipay, listOf("交易提醒", "你有一笔0元的支出，点击领取5元奖励。"))?.cents == null)
    check(PaymentParser.parse(alipay, listOf("活动提醒", "你有一笔12.34元的支出")) == null)
    check(PaymentChannel.fromPackage("com.example.other") == null)
    println("Synthetic payment parser checks passed")
}
