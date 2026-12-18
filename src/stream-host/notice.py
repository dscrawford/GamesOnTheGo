"""One line on the stream for a while, for a "GOTG game" started with no request."""

import os
import sys
import time

import pygame

SECONDS = float(os.environ.get("GOTG_STREAM_NOTICE_SECONDS", "10"))


def main() -> None:
    pygame.display.init()
    pygame.font.init()
    screen = pygame.display.set_mode((0, 0), pygame.FULLSCREEN)
    width, height = screen.get_size()
    font = pygame.font.Font(None, max(24, height // 12))
    text = font.render(sys.argv[1], True, (235, 235, 235))
    screen.fill((16, 16, 20))
    screen.blit(text, text.get_rect(center=(width // 2, height // 2)))
    pygame.display.flip()
    end = time.monotonic() + SECONDS
    while time.monotonic() < end:
        # A compositor that is not answered takes the window for a hung one.
        for event in pygame.event.get():
            if event.type == pygame.QUIT:
                return
        time.sleep(0.1)


if __name__ == "__main__":
    main()
