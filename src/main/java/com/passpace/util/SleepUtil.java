package com.passpace.util;

/** 잠깐 기다리기 (외부 사이트·API 호출 사이 간격, 재시도 대기) */
public final class SleepUtil {

    private SleepUtil() {
    }

    /** ms 만큼 기다린다. 기다리는 중에 중단 요청이 오면 바로 돌아오고 스레드의 중단 표시는 남겨 둔다 */
    public static void sleep(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }
}
