package com.tntlikely.beecount

/**
 * 从通知文本抽取金额/方向/卡尾号/渠道。
 *
 * 规则来自真实样本：金额必须带 ¥ / 人民币 / 元，否则卡号和「[2条]」会被当成金额；
 * 微信标题恒为"微信支付"，方向只能看正文。
 */
data class ParsedNotification(
    /** 解析出的金额，null 表示无法确定。 */
    val amount: Double?,
    /** income / expense / unknown */
    val direction: String,
    /** 银行卡尾号（4 位），用于自动匹配账户。 */
    val cardTail: String?,
    /** 渠道提示：财付通 / 支付宝 / 云闪付 等，用于判断分类。 */
    val channelHint: String?,
    /** 折叠了几条（微信的 [N条] 前缀），>1 表示前面还有内容拿不到。 */
    val foldedCount: Int,
    /** 剥掉折叠前缀后的正文，便于阅读与后续规则匹配。 */
    val cleanedText: String,
)

object NotificationParser {

    /** 收入方向的动词。 */
    private val INCOME_WORDS = listOf(
        "到账", "入账", "收入", "存入", "汇入", "退款", "退回", "转入",
    )

    /** 支出方向的动词。 */
    private val EXPENSE_WORDS = listOf(
        "支出", "扣款", "扣费", "消费", "付款", "支付", "转出", "取现", "缴费",
    )

    /** 需要排除的数字上下文：卡号、单号、笔数、日期时间。 */
    private val AMOUNT_EXCLUDE_PREFIX = listOf(
        "尾号", "账户", "帐号", "卡号", "单号", "流水", "订单", "交易号", "共", "折",
    )

    private val CURRENCY_SYMBOL_AMOUNT =
        Regex("""[¥￥]\s*(\d{1,7}(?:\.\d{1,2})?)""")
    private val RMB_PREFIX_AMOUNT =
        Regex("""人民币\s*(\d{1,7}(?:\.\d{1,2})?)""")
    private val YUAN_SUFFIX_AMOUNT =
        Regex("""(\d{1,7}(?:\.\d{1,2})?)\s*元""")

    private val CARD_TAIL_PATTERNS = listOf(
        Regex("""尾号\s*(\d{4})"""),
        Regex("""账户\s*(\d{4})"""),
        Regex("""帐号\s*(\d{4})"""),
        Regex("""卡号\s*(\d{4})"""),
        Regex("""末四位\s*(\d{4})"""),
    )

    private val CHANNEL_HINTS = listOf(
        "财付通", "支付宝", "云闪付", "银联", "微信支付", "京东支付", "美团支付", "抖音支付",
    )

    private val FOLDED_PREFIX = Regex("""^\s*\[(\d+)条]\s*""")
    private val WECHAT_TITLE_PREFIX = Regex("""^\s*微信支付\s*[:：]\s*""")

    fun parse(title: String, text: String): ParsedNotification {
        var cleaned = text.trim()
        var folded = 0

        FOLDED_PREFIX.find(cleaned)?.let {
            folded = it.groupValues[1].toIntOrNull() ?: 0
            cleaned = cleaned.replaceFirst(FOLDED_PREFIX, "")
        }
        cleaned = cleaned.replaceFirst(WECHAT_TITLE_PREFIX, "").trim()

        val haystack = "$title $cleaned"
        val amount = extractAmount(haystack)
        val direction = detectDirection(cleaned.ifEmpty { title })
        val channel = CHANNEL_HINTS.firstOrNull { haystack.contains(it) }

        return ParsedNotification(
            amount = amount,
            direction = direction,
            cardTail = extractCardTail(haystack),
            channelHint = channel,
            foldedCount = folded,
            cleanedText = cleaned,
        )
    }

    /**
     * 金额抽取：按可信度依次尝试 货币符号前缀 -> 人民币前缀 -> 元后缀。
     * 命中后还要校验数字前面的上下文，排除卡号/单号。
     */
    private fun extractAmount(text: String): Double? {
        for (regex in listOf(CURRENCY_SYMBOL_AMOUNT, RMB_PREFIX_AMOUNT, YUAN_SUFFIX_AMOUNT)) {
            for (match in regex.findAll(text)) {
                val raw = match.groupValues[1]
                val value = raw.toDoubleOrNull() ?: continue
                if (value <= 0.0 || value >= 10_000_000.0) continue
                val start = match.range.first
                val before = text.substring(maxOf(0, start - 4), start)
                if (AMOUNT_EXCLUDE_PREFIX.any { before.contains(it) }) continue
                return value
            }
        }
        return null
    }

    private fun extractCardTail(text: String): String? {
        for (regex in CARD_TAIL_PATTERNS) {
            val tail = regex.find(text)?.groupValues?.getOrNull(1)
            if (!tail.isNullOrEmpty()) return tail
        }
        return null
    }

    /**
     * 方向判定：先看收入动词，再看支出动词。
     *
     * 收入优先的理由：样本里"个人收款码到账"含"收款"字样也含"支付"（标题是微信支付），
     * 如果先判支出会误判。真正的支出通知（扣款/消费/支出）不会出现"到账/入账"。
     */
    private fun detectDirection(text: String): String {
        if (INCOME_WORDS.any { text.contains(it) }) return "income"
        if (EXPENSE_WORDS.any { text.contains(it) }) return "expense"
        return "unknown"
    }
}
