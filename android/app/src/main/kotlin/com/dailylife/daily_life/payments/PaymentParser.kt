package com.dailylife.daily_life.payments

internal enum class PaymentChannel(val packageName: String) {
    WECHAT("com.tencent.mm"),
    ALIPAY("com.eg.android.AlipayGphone");

    companion object {
        fun fromPackage(name: String) = entries.firstOrNull { it.packageName == name }
    }
}

internal data class PaymentFields(
    val type: String,
    val cents: Long?,
    val merchant: String?,
    val transactionTime: String?,
    val transactionId: String?,
    val issue: String?,
    val isPaymentReference: Boolean = false,
    val messageCount: Int? = null,
)

internal object PaymentParser {
    private val positive = Regex("支付成功|付款成功|消费成功|已支付|支付金额|付款金额|支出金额|微信支付凭证|支付宝支付凭证")
    private val refund = Regex("退款成功|退款到账|已退款")
    private val transfer = Regex("转账成功|转账到账")
    private val excluded = Regex("验证码|支付失败|付款失败|交易失败|待支付|待付款|未支付|未付款|请支付|支付即可|支付后|付款后|支付申请|付款申请|账单提醒|促销|优惠券|收款成功|收款到账|退款中|退款失败")
    private const val number = """([0-9]{1,9}(?:\.[0-9]{1,2})?)(?![\d.,])"""
    private val alipayDebit = Regex("""^(?:交易提醒[:：]\s*)?你有一笔\s*[¥￥]?\s*$number\s*元的支出(?=$|[，,。.!！\s])""")
    private val labelled = Regex("""(?:实付金额|实付|实际支付|支付金额|付款金额|消费金额|支出金额|退款金额|转账金额)\s*[:：]?\s*[¥￥]?\s*$number""")
    private val currency = Regex("""[¥￥]\s*$number|(?<![\d.,])$number\s*元""")
    private val merchant = Regex("""(?:商户名称|商家名称|商户|商家|收款方|交易商户)\s*[:：]\s*([^\r\n]{1,60})""")
    private val paid = Regex("支付成功|付款成功|消费成功|已支付|已付款")
    private val personalTransfer = Regex("个人收款|好友转账")
    private val cashMovement = Regex("基金申购|基金认购|理财申购|投资理财|购买理财|余额充值|账户充值|零钱充值|余额宝转入|余额宝转出|提现|资金划转|账户互转|收到转账|向你转账")
    private val countedWechat = Regex("""^\[(\d+)条]\s*微信支付[:：]""")
    private val time = Regex("""(?:交易时间|支付时间|付款时间|退款时间)\s*[:：]\s*(\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?\s+\d{1,2}:\d{2}(?::\d{2})?)""")
    private val id = Regex("""(?<!原)(退款单号|转账单号|交易单号|交易号|支付单号|订单号)\s*[:：]\s*([A-Za-z0-9-]{8,64})(?![A-Za-z0-9-])""")
    private val wechatChatMarker = Regex("""^(?:[^\r\n\[\]【】]{1,80}[:：]\s*)?(?:\[(微信红包|红包|转账)]|【(微信红包|红包|转账)】)""")
    private val wechatRedPacketStatus = Regex("红包发送成功|红包已领取|红包领取成功|红包到账")
    private val wechatRedPacketAmount = Regex("""(?:红包金额|领取金额)\s*[:：]?\s*[¥￥]?\s*$number""")

    fun parse(channel: PaymentChannel, lines: List<String>): PaymentFields? {
        val content = lines.distinct().joinToString("\n")
        if (channel == PaymentChannel.WECHAT && lines.none(::hasWechatPaymentSource)) {
            return wechatChatHint(lines)
        }
        if (excluded.containsMatchIn(content)) return null
        val debitMatches = if (channel == PaymentChannel.ALIPAY && lines.any {
                it.trim() == "交易提醒" || it.trimStart().startsWith("交易提醒：") || it.trimStart().startsWith("交易提醒:")
            }) {
            lines.mapNotNull { alipayDebit.find(it.trimStart()) }
        } else {
            emptyList()
        }
        val successfulPayment = debitMatches.isNotEmpty() || paid.containsMatchIn(content)
        val type = when {
            refund.containsMatchIn(content) -> "退款"
            transfer.containsMatchIn(content) -> "转账"
            channel == PaymentChannel.WECHAT && wechatRedPacketStatus.containsMatchIn(content) -> "红包"
            successfulPayment && personalTransfer.containsMatchIn(content) -> "转账"
            cashMovement.containsMatchIn(content) -> if (successfulPayment) "非消费" else return null
            successfulPayment && !content.contains("红包") -> "消费"
            positive.containsMatchIn(content) -> "待确认"
            else -> return null
        }
        val amountPattern = if (type == "红包") wechatRedPacketAmount else labelled
        val labelledAmounts = amountPattern.findAll(content).mapNotNull { cents(it.groupValues[1]) }.toSet()
        val amounts = if (debitMatches.isNotEmpty()) {
            (debitMatches.mapNotNull { cents(it.groupValues[1]) } + labelledAmounts).toSet()
        } else if (type == "红包") {
            labelledAmounts
        } else labelledAmounts.ifEmpty {
            currency.findAll(content).mapNotNull {
                cents(it.groupValues[1].ifEmpty { it.groupValues[2] })
            }.toSet()
        }
        val issue = when {
            amounts.isEmpty() -> "通知包含支付线索，未找到可识别金额"
            amounts.size > 1 -> "通知中有多个金额，无法确定实付金额"
            else -> null
        }
        fun reliable(label: String) = when (type) {
            "消费" -> label in setOf("交易单号", "交易号", "支付单号")
            "退款" -> label == "退款单号"
            "转账" -> label == "转账单号"
            else -> false
        }
        val references = id.findAll(content).toList()
        val reference = references.firstOrNull { reliable(it.groupValues[1]) } ?: references.firstOrNull()
        return PaymentFields(
            type, amounts.singleOrNull(),
            merchant.find(content)?.groupValues?.get(1)?.trim()?.takeIf { it.isNotEmpty() },
            time.find(content)?.groupValues?.get(1),
            reference?.groupValues?.get(2),
            issue,
            reference?.groupValues?.get(1)?.let(::reliable) == true,
            if (channel == PaymentChannel.WECHAT) lines.firstNotNullOfOrNull {
                countedWechat.find(it.trimStart())?.groupValues?.get(1)?.toIntOrNull()
            } else null,
        )
    }

    private fun hasWechatPaymentSource(line: String): Boolean {
        val text = line.trimStart()
        return text.trimEnd() == "微信支付" || text.startsWith("微信支付凭证") ||
            text.startsWith("微信支付:") || text.startsWith("微信支付：") || countedWechat.containsMatchIn(text)
    }

    private fun wechatChatHint(lines: List<String>): PaymentFields? {
        val types = lines.mapNotNull { line ->
            wechatChatMarker.find(line.trimStart())?.let {
                val marker = it.groupValues[1].ifEmpty { it.groupValues[2] }
                if (marker == "转账") "转账" else "红包"
            }
        }.toSet()
        val type = types.singleOrNull() ?: return null
        return PaymentFields(
            type, null, null, null, null,
            "收到微信聊天提醒，无法确认金额或交易是否完成",
        )
    }

    private fun cents(amount: String): Long? {
        val whole = amount.substringBefore('.').toLong()
        val fraction = amount.substringAfter('.', "").padEnd(2, '0').toLong()
        return (whole * 100 + fraction).takeIf { it > 0 }
    }
}
