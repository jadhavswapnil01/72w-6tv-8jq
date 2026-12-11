package com.example.saarthi_core.guardian.cells

/**
 * The telecom circle a network code belongs to (India, MCC 404/405), from the ITU-T E.212 list as Wikipedia
 * compiles it ("Mobile network codes in ITU region 4xx"). A circle is a service area, usually a state or two:
 * a coarse "where", good for a label when nothing finer is known. Older networks (merged or shut down) stay
 * in, because their codes still appear on SIMs and in towers.
 */
object TelecomCircles {
    data class Circle(val name: String, val states: List<String>)

    private val mcc404 = listOf(
        "01 Haryana",
        "02 Punjab",
        "03 Himachal Pradesh",
        "04 Delhi & NCR",
        "05 Gujarat",
        "07 Andhra Pradesh and Telangana",
        "09 Assam",
        "10 Delhi & NCR",
        "11 Delhi & NCR",
        "12 Haryana",
        "13 Andhra Pradesh and Telangana",
        "14 Punjab",
        "15 Uttar Pradesh (East)",
        "16 North East",
        "17 West Bengal",
        "18 Himachal Pradesh",
        "19 Kerala",
        "20 Mumbai",
        "21 Mumbai",
        "22 Maharashtra & Goa",
        "23 West Bengal",
        "24 Gujarat",
        "25 Bihar",
        "27 Maharashtra & Goa",
        "28 Odisha",
        "29 Assam",
        "30 Kolkata",
        "31 Kolkata",
        "33 North East",
        "34 Haryana",
        "35 Himachal Pradesh",
        "36 Bihar & Jharkhand",
        "37 Jammu & Kashmir",
        "38 Assam",
        "40 Chennai",
        "41 Chennai",
        "42 Tamil Nadu",
        "43 Tamil Nadu",
        "44 Karnataka",
        "45 Karnataka",
        "46 Kerala",
        "49 Andhra Pradesh and Telangana",
        "50 North East",
        "51 Himachal Pradesh",
        "52 Odisha",
        "53 Punjab",
        "54 Uttar Pradesh (West)",
        "55 Uttar Pradesh (East)",
        "56 Uttar Pradesh (West)",
        "57 Gujarat",
        "58 Madhya Pradesh & Chhattisgarh",
        "59 Rajasthan",
        "60 Rajasthan",
        "62 Jammu & Kashmir",
        "64 Chennai",
        "66 Maharashtra & Goa",
        "67 Madhya Pradesh & Chhattisgarh",
        "68 Delhi & NCR",
        "69 Mumbai",
        "70 Rajasthan",
        "71 Karnataka",
        "72 Kerala",
        "73 Andhra Pradesh and Telangana",
        "74 West Bengal",
        "75 Bihar",
        "76 Odisha",
        "77 North East",
        "78 Madhya Pradesh & Chhattisgarh",
        "79 Andaman & Nicobar",
        "80 Tamil Nadu",
        "81 Kolkata",
        "83 Kolkata",
        "84 Chennai",
        "85 West Bengal",
        "86 Karnataka",
        "88 Punjab",
        "90 Maharashtra",
        "91 Kolkata",
        "92 Mumbai",
        "93 Madhya Pradesh",
        "94 Tamil Nadu",
        "95 Kerala",
        "96 Haryana",
        "97 Uttar Pradesh (West)",
        "98 Gujarat",
    )

    private val mcc405 = listOf(
        "01 Andhra Pradesh",
        "03 Bihar",
        "04 Chennai",
        "05 Delhi & NCR",
        "06 Gujarat",
        "07 Haryana",
        "08 Himachal Pradesh",
        "09 Jammu & Kashmir",
        "10 Karnataka",
        "11 Kerala",
        "12 Kolkata",
        "13 Maharashtra & Goa",
        "14 Madhya Pradesh",
        "15 Mumbai",
        "17 Odisha",
        "18 Punjab",
        "19 Rajasthan",
        "20 Tamil Nadu",
        "21 Uttar Pradesh (East)",
        "22 Uttar Pradesh (West)",
        "23 West Bengal",
        "51 West Bengal",
        "52 Bihar",
        "53 Odisha",
        "54 Uttar Pradesh (East)",
        "55 Jammu & Kashmir",
        "56 Assam",
        "66 Uttar Pradesh (West)",
        "67 West Bengal",
        "750 Jammu & Kashmir",
        "751 Assam",
        "752 Bihar & Jharkhand",
        "753 Odisha",
        "754 Himachal Pradesh",
        "755 North East",
        "756 Madhya Pradesh & Chhattisgarh",
        "799 Mumbai",
        "847 Karnataka",
        "851 Punjab",
        "854 Andhra Pradesh",
        "855 Assam",
        "856 Bihar",
        "857 Gujarat",
        "858 Haryana",
        "860 Mumbai",
        "861 Karnataka",
        "862 Kerala",
        "863 Madhya Pradesh",
        "864 Maharashtra",
        "865 North East",
        "866 Odisha",
        "867 Punjab",
        "868 Rajasthan",
        "869 Tamil Nadu",
        "870 Uttar Pradesh (West)",
        "871 Uttar Pradesh (East)",
        "872 Delhi",
        "873 Kolkata",
        "874 Mumbai",
    )

    private val table: Map<String, String> by lazy {
        buildMap {
            for (row in mcc404) put("404-${row.substringBefore(' ').trimStart('0')}", row.substringAfter(' '))
            for (row in mcc405) put("405-${row.substringBefore(' ').trimStart('0')}", row.substringAfter(' '))
        }
    }

    /** The circle for an MCC and MNC ("404", "22" or "022"); null for a network outside the list. */
    fun circle(mcc: String, mnc: String): Circle? {
        val name = table["$mcc-${mnc.trimStart('0')}"] ?: return null
        return Circle(name, statesOf(name))
    }

    /** "Maharashtra & Goa" -> [Maharashtra, Goa]; a city circle names its state. */
    private fun statesOf(name: String): List<String> = when (name) {
        "Mumbai" -> listOf("Maharashtra")
        "Kolkata" -> listOf("West Bengal")
        "Chennai" -> listOf("Tamil Nadu")
        "Delhi", "Delhi & NCR" -> listOf("Delhi")
        "North East" -> listOf("Assam", "Meghalaya", "Manipur", "Mizoram", "Nagaland", "Tripura", "Arunachal Pradesh")
        else -> name.replace(" and ", " & ").replace(Regex("\\s*\\(.*\\)"), "").split(" & ", "/").map { it.trim() }.filter { it.isNotEmpty() }
    }
}
