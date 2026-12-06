package com.passpace.util;

import java.time.LocalDate;
import java.time.ZoneId;

/**
 * [동건] 학습계획·상담에서 쓰는 "오늘". 서버가 어느 시간대에서 돌든 한국 날짜를 쓴다.
 * (밀린 학습·재편성·계획 계산이 서로 다른 "오늘"을 보지 않게 한 곳에서만 정한다.)
 */
public final class KoreaClock {

    public static final ZoneId ZONE = ZoneId.of("Asia/Seoul");

    private KoreaClock() {
    }

    public static LocalDate today() {
        return LocalDate.now(ZONE);
    }
}
