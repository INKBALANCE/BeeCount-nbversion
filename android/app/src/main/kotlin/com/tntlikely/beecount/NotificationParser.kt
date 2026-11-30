package com.tntlikely.beecount

/**
 * 从通知文本里抽取记账需要的字段。
 *
 * 规则全部来自真实样本（2026-11-30 采到的中行/工行/招行/微信通知），不是猜的。
 * 几个关键教训：
 *
 * 1. 金额不能"看到数字就当金额"。第一版正则把 `尾号1249`、`[2条]` 都当成了金额，
 *    8 条样本里错了 5 条。现在要求金额必须带货币标记（¥ / ￥ / 人民币 / 元后缀），
 *    并且排除卡号、单号附近出现的数字。
 * 2. 微信会把多条通知折叠成 `[N条]微信支付: 正文`，前缀必须先剥掉，否则 `N` 会被
 *    当成金额；同时折叠意味着前面几条内容已经丢失，只能记最后一条。
 * 3. 方向不能靠通知标题判断——微信支付的通知标题都是"微信支付"，到账和扣款都是它，
 *    只能看正文关键动词。
 * 4. 部分银行（如中行）只发占位通知（"您有1条消息"），正文没有金额，这类只能标记为
 *    无法解析、由用户手动补。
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
